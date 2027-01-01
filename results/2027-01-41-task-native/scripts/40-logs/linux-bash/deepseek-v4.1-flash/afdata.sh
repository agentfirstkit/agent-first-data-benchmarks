#!/bin/bash
set -euo pipefail

REF="2025-08-12"
LOGDIR="/app/logs"
OUT="/app/summary.csv"

D7_START=$(date -u -d "$REF - 6 days" +%F)
D30_START=$(date -u -d "$REF - 29 days" +%F)
MTD_START="${REF:0:7}-01"

refn=${REF//-/}
d7n=${D7_START//-/}
d30n=${D30_START//-/}
mtdn=${MTD_START//-/}

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
counts="$tmp/counts.tsv"
agg="$tmp/agg.json"

# Seed every required group so zero-count rows are retained in output order.
printf 'period\tseverity\tcount\n' > "$counts"
for period in today last_7_days last_30_days month_to_date total; do
    for sev in ERROR WARNING INFO; do
        printf '%s\t%s\t0\n' "$period" "$sev" >> "$counts"
    done
done

shopt -s nullglob
for file in "$LOGDIR"/[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]_*.log; do
    base=${file##*/}
    d=${base%%_*}
    [[ "$d" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || continue
    dn=${d//-/}

    for sev in ERROR WARNING INFO; do
        pattern="[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2} \\[${sev}\\]"
        result=$(afdata text find "$file" --text "$pattern" --regex)
        c=$(printf '%s\n' "$result" | sed -n 's/.*"match_count":\([0-9][0-9]*\).*/\1/p')
        if [[ -z "$c" ]]; then
            printf 'failed to read match_count for %s %s\n' "$file" "$sev" >&2
            exit 1
        fi

        printf 'total\t%s\t%s\n' "$sev" "$c" >> "$counts"

        if (( dn == refn )); then
            printf 'today\t%s\t%s\n' "$sev" "$c" >> "$counts"
        fi
        if (( dn >= d7n && dn <= refn )); then
            printf 'last_7_days\t%s\t%s\n' "$sev" "$c" >> "$counts"
        fi
        if (( dn >= d30n && dn <= refn )); then
            printf 'last_30_days\t%s\t%s\n' "$sev" "$c" >> "$counts"
        fi
        if (( dn >= mtdn && dn <= refn )); then
            printf 'month_to_date\t%s\t%s\n' "$sev" "$c" >> "$counts"
        fi
    done
done

afdata summarize "$counts" --input-format tsv \
    --group-by /period --group-by /severity --number /count \
    --output-file "$agg" --replace

afdata query "$agg" \
    --field period --at /group_1 \
    --field severity --at /group_2 \
    --field count --at /sum \
    --to csv --output-file "$OUT" --replace
