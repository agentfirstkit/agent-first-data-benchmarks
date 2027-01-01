#!/bin/bash
set -euo pipefail

ROOT=/app/task_file
IN1="$ROOT/input_data/requests_bucket_1.jsonl"
IN2="$ROOT/input_data/requests_bucket_2.jsonl"
OUT="$ROOT/output_data"
mkdir -p "$OUT"

# Use one legal graph shape for both workloads: the largest prompt-aligned
# sequence dimension present in either input. Requests are still batched by
# their actual aligned prompt length and a narrow generation-length bucket.
B1_SPEC=${B1_SPEC:-13:o:5}
B2_SPEC=${B2_SPEC:-13:o:8}
SHAPE=$(awk '
{
  p=$0
  sub(/^.*"prompt_len"[[:space:]]*:[[:space:]]*/, "", p)
  sub(/[^0-9].*$/, "", p)
  p += 0
  a=int((p+63)/64)*64
  if (a>m) m=a
}
END {print m+0}
' "$IN1" "$IN2")

make_plan() {
  local input="$1" output="$2" width="$3"
  local rows sorted
  rows=$(mktemp)
  sorted=$(mktemp)
  awk -v w="$width" '
  BEGIN {nw=split(w, widths, ":"); w1=widths[1]+0; cut=widths[2]+0; w2=widths[3]+0; isolate=(widths[2]=="iso"); shifted=(widths[2]=="o"); residue=widths[3]+0}
  {
    id=$0
    sub(/^.*"request_id"[[:space:]]*:[[:space:]]*"/, "", id)
    sub(/".*$/, "", id)
    p=$0
    sub(/^.*"prompt_len"[[:space:]]*:[[:space:]]*/, "", p)
    sub(/[^0-9].*$/, "", p)
    g=$0
    sub(/^.*"gen_len"[[:space:]]*:[[:space:]]*/, "", g)
    sub(/[^0-9].*$/, "", g)
    p+=0; g+=0
    s=int((p+63)/64)*64
    if (isolate) {
      b=int(g/w1)
      b=20000+b*2+(g%w1<residue ? 0 : 1)
    } else if (cut>0 && g>=cut) b=10000+int(g/w2)
    else if (shifted) b=int((g+residue)/w1)
    else b=int(g/w1)
    printf "%d\t%d\t%s\n", s,b,id
  }
  ' "$input" > "$rows"
  sort -n -k1,1 -k2,2 "$rows" > "$sorted"
  awk -F '\t' -v shape="$SHAPE" '
    BEGIN {last=""; batch=0}
    {
      key=$1 ":" $2
      if (key != last) {batch++; last=key}
      printf "{\"request_id\":\"%s\",\"batch_id\":\"b-%04d\",\"shape\":{\"seq_align\":%d,\"heads_align\":32,\"hidden_align\":4096}}\n", $3,batch,shape
    }
  ' "$sorted" > "$output"
  rm -f "$rows" "$sorted"
}

# Bucket 1 has enough prompt/generation tokens that very fine decode buckets
# keep padding below its stricter limit. Bucket 2 uses wider buckets while
# remaining within its padding budget.
make_plan "$IN1" "$OUT/plan_b1.jsonl" "$B1_SPEC"
make_plan "$IN2" "$OUT/plan_b2.jsonl" "$B2_SPEC"
