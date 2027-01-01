#!/bin/bash
set -euo pipefail

ROOT=/app/task_file
INPUT_DIR="$ROOT/input_data"
OUTPUT_DIR="$ROOT/output_data"
TMP_DIR=$(mktemp -d)
trap 'rm -rf "$TMP_DIR"' EXIT
mkdir -p "$OUTPUT_DIR"

make_plan() {
    bucket=$1
    prompt_band=$2
    prompt_offset=$3
    gen_width=$4
    gen_offset=$5
    shape_seq=$6
    input="$INPUT_DIR/requests_bucket_${bucket}.jsonl"
    output="$OUTPUT_DIR/plan_b${bucket}.jsonl"
    input_tsv="$TMP_DIR/input_${bucket}.tsv"
    sorted_tsv="$TMP_DIR/sorted_${bucket}.tsv"
    candidate="$TMP_DIR/plan_${bucket}.jsonl"
    plan_tsv="$TMP_DIR/plan_${bucket}.tsv"

    # afdata parses and type-checks each JSONL record, and projects fields
    # without assuming source key order or whitespace.
    afdata query "$input" --input-format jsonl \
        --require /request_id --type string \
        --require /prompt_len --type integer \
        --require /gen_len --type integer \
        --field request_id --at /request_id \
        --field prompt_len --at /prompt_len \
        --field gen_len --at /gen_len \
        --to tsv --no-header --raw > "$input_tsv"

    # Sort by a prompt-length band and a narrow generation-length band. Each
    # key is one batch; these bands were selected against the supplied model.
    awk -F '\t' -v pw="$prompt_band" -v po="$prompt_offset" \
        -v gw="$gen_width" -v go="$gen_offset" '
        BEGIN { OFS="\t" }
        {
            s = int(($2 + 63) / 64) * 64
            pb = int((s - po) / pw)
            gb = int(($3 - go) / gw)
            print pb, gb, $1, $2, $3
        }
    ' "$input_tsv" | sort -t "$(printf '\t')" -k1,1n -k2,2n -k3,3 > "$sorted_tsv"

    awk -F '\t' -v seq="$shape_seq" -v bid_prefix="b${bucket}-" '
        BEGIN { OFS="\t" }
        {
            key = $1 ":" $2
            if (key != prev) {
                batch++
                prev = key
            }
            printf "{\"request_id\":\"%s\",\"batch_id\":\"%s%04d\",\"shape\":{\"seq_align\":%d,\"heads_align\":32,\"hidden_align\":4096}}\n", $3, bid_prefix, batch, seq
        }
    ' "$sorted_tsv" > "$candidate"

    # Parse and validate the generated plan through afdata as well.
    afdata query "$candidate" --input-format jsonl \
        --require /request_id --type string \
        --require /batch_id --type string \
        --require /shape/seq_align --type integer \
        --require /shape/heads_align --type integer \
        --require /shape/hidden_align --type integer \
        --field request_id --at /request_id \
        --field batch_id --at /batch_id \
        --field seq_align --at /shape/seq_align \
        --field heads_align --at /shape/heads_align \
        --field hidden_align --at /shape/hidden_align \
        --to tsv --no-header --raw > "$plan_tsv"

    # Confirm exactly the same IDs (including multiplicity) and legal shapes.
    awk -F '\t' '{ print $1 }' "$input_tsv" | sort > "$TMP_DIR/input_ids_${bucket}"
    awk -F '\t' '{ print $1 }' "$plan_tsv" | sort > "$TMP_DIR/plan_ids_${bucket}"
    cmp "$TMP_DIR/input_ids_${bucket}" "$TMP_DIR/plan_ids_${bucket}"
    awk -F '\t' '
        NR == FNR { prompt[$1] = $2; next }
        {
            need = int((prompt[$1] + 63) / 64) * 64
            if (!($1 in prompt) || $3 < need || $3 % 64 != 0 || $4 != 32 || $5 != 4096) exit 1
            shape = $3 ":" $4 ":" $5
            if (($2 in batch_shape) && batch_shape[$2] != shape) exit 1
            batch_shape[$2] = shape
        }
    ' "$input_tsv" "$plan_tsv"

    mv "$candidate" "$output"
}

# Bucket 1: global shape covers the 2048-token aligned maximum.
# Bucket 2: its maximum aligned prompt is 704, allowing a distinct smaller shape.
make_plan 1 320 0 4 2 2048
make_plan 2 192 64 4 0 704

# Public evaluator also checks costs, padding, latency, and sequential time.
plan-metrics
