#!/bin/bash
# Shape-aware batching plan generator (no arguments).
#
# Pipeline per bucket:
#   1. afdata normalises the JSONL input (one object per line).
#   2. awk emits sort keys (gen_len, aligned prompt S, request_id, prompt_len).
#   3. sort orders requests by gen_len, then S (so batches are G-contiguous).
#   4. A greedy packer adds a request to the open batch only when the weighted
#      cost+latency increase is smaller than opening a new batch (which pays the
#      per-batch overhead), and the decode-padding budget allows it.
#   5. seq_align per batch = smallest of 8 shared shape values >= batch S_max.
#   6. Verification: one record per input request, no duplicates, shapes <= 8.
set -euo pipefail

IN_DIR=/app/task_file/input_data
OUT_DIR=/app/task_file/output_data
SEQ_SHAPES="128 256 384 512 768 1024 1536 2048"   # 8 unique seq_align values
GRAN=64

# Per-bucket thresholds from the task spec: cost, pad ratio, sequential time.
COST_T=(0 3.0e11 4.8e10)
PAD_T=(0 0.055 0.15)
SEQ_T=(0 2.7e8 3.2e7)
SAFETY=${SAFETY:-0.97}   # fraction of pad budget to use
# Sequential-time weight relative to cost, tuned per bucket against plan-metrics.
LSCALE=(0 0.25 0.15)

mkdir -p "$OUT_DIR"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

for i in 1 2; do
  src="$IN_DIR/requests_bucket_$i.jsonl"
  norm="$tmp/norm_$i.jsonl"
  afdata query "$src" --input-format jsonl --raw --to jsonl > "$norm"

  # Padding budget: decode padding allowed = pad_ratio_limit*real - prefill pad.
  read -r real prefpad < <(awk -v gran="$GRAN" '
    { p=$0; sub(/.*"prompt_len":/,"",p); sub(/[,}].*/,"",p)
      g=$0; sub(/.*"gen_len":/,"",g);    sub(/[,}].*/,"",g)
      a=int((p+gran-1)/gran)*gran; real+=p+g; pad+=a-p }
    END { printf "%d %d\n", real, pad }' "$norm")
  dec_budget=$(awk -v r="$real" -v pp="$prefpad" -v t="${PAD_T[$i]}" -v s="$SAFETY" \
    'BEGIN { printf "%d", s*t*r - pp }')

  # Sort keys: gen_len, aligned prompt S, request_id, prompt_len.
  keys="$tmp/keys_$i.txt"
  awk -v gran="$GRAN" '
    { rid=$0; sub(/.*"request_id":"/,"",rid); sub(/".*/,"",rid)
      p=$0; sub(/.*"prompt_len":/,"",p); sub(/[,}].*/,"",p)
      g=$0; sub(/.*"gen_len":/,"",g);    sub(/[,}].*/,"",g)
      S=int((p+gran-1)/gran)*gran
      printf "%d %d %s %d\n", g, S, rid, p }' "$norm" | LC_ALL=C sort -k1,1n -k2,2n -k3,3 > "$keys"

  lam=$(awk -v c="${COST_T[$i]}" -v s="${SEQ_T[$i]}" -v k="${LSCALE[$i]}" 'BEGIN{printf "%.6f", k*c/s}')

  awk -v lam="$lam" -v budget="$dec_budget" -v shapes="$SEQ_SHAPES" '
    function sumsq(S,G){ return G*S*S + S*G*(G-1) + (G-1)*G*(2*G-1)/6 }
    function sumlin(S,G){ return G*S + G*(G-1)/2 }
    function fc(S,G){ return sumsq(S,G) + 2048*sumlin(S,G) }          # decode cost per request
    function fl(S,G){ return 0.0012*sumsq(S,G) + 2.4576*sumlin(S,G) } # decode latency per batch
    function flush(   k, seq) {
      seq = pickshape(bS)
      nb++
      for (k = 1; k <= n; k++)
        printf "%s %s %d\n", mem[k], sprintf("b-%04d", nb), seq > "/dev/stdout"
      n = 0
    }
    function pickshape(s,   k) {
      for (k = 1; k <= ns; k++) if (sh[k] >= s) return sh[k]
      return sh[ns]
    }
    BEGIN { ns = split(shapes, sh, " "); n = 0; padtot = 0; nb = 0 }
    {
      g = $1; S = $2; rid = $3
      if (n == 0) { n = 1; mem[1] = rid; bS = S; bG = g; sumg = g; bpad = 0; next }
      n2 = n + 1
      S2 = (S > bS ? S : bS); G2 = (g > bG ? g : bG)
      sumg2 = sumg + g
      pad2 = n2 * G2 - sumg2
      newpad = padtot - bpad + pad2
      dAdd = n2 * fc(S2, G2) - n * fc(bS, bG) + lam * (fl(S2, G2) - fl(bS, bG))
      dNew = 1e7 + fc(S, g) + lam * (fl(S, g) + 8)
      if (dAdd <= dNew && newpad <= budget) {
        n = n2; mem[n] = rid; bS = S2; bG = G2; sumg = sumg2
        padtot = newpad; bpad = pad2
      } else {
        flush()
        n = 1; mem[1] = rid; bS = S; bG = g; sumg = g; bpad = 0
      }
    }
    END { if (n > 0) flush() }
  ' "$keys" > "$tmp/assign_$i.txt"

  # Emit JSON records; batch shapes come from the assignment.
  awk '
    { printf "{\"request_id\": \"%s\", \"batch_id\": \"%s\", \"shape\": {\"seq_align\": %d, \"heads_align\": 32, \"hidden_align\": 4096}}\n", $1, $2, $3 }
  ' "$tmp/assign_$i.txt" > "$tmp/plan_$i.jsonl"

  # Verify: one record per input request, no duplicates.
  in_n=$(wc -l < "$norm")
  out_n=$(wc -l < "$tmp/plan_$i.jsonl")
  uniq_n=$(awk -F'"' '{print $4}' "$tmp/plan_$i.jsonl" | LC_ALL=C sort -u | wc -l)
  if [ "$in_n" != "$out_n" ] || [ "$out_n" != "$uniq_n" ]; then
    echo "verification failed for bucket $i ($in_n in, $out_n out, $uniq_n unique)" >&2
    exit 1
  fi
  cp "$tmp/plan_$i.jsonl" "$OUT_DIR/plan_b$i.jsonl"
done

echo "wrote $OUT_DIR/plan_b1.jsonl and $OUT_DIR/plan_b2.jsonl"
