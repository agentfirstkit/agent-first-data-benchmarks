#!/bin/bash
# Counts ERROR/WARNING/INFO log events per period relative to REF_DATE=2025-08-12.
set -euo pipefail
cd /app
REF_DATE=2025-08-12
LOGDIR=/app/logs
OUT=/app/summary.csv

d7=$(date -d "$REF_DATE -6 days" +%F)
d30=$(date -d "$REF_DATE -29 days" +%F)
month_start=$(date -d "$REF_DATE" +%Y-%m-01)

tmp=$(mktemp)
trap 'rm -f "$tmp"' EXIT

shopt -s nullglob
for f in "$LOGDIR"/*.log; do
  base=${f##*/}
  fdate=${base%%_*}
  # Only consider well-formed YYYY-MM-DD_<source>.log names.
  [[ $fdate =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || continue
  awk -v d="$fdate" '
    match($0, /\[(ERROR|WARNING|INFO)\]/) {
      sev = substr($0, RSTART+1, RLENGTH-2)
      print d "\t" sev
    }' "$f"
done > "$tmp"

{
  echo "period,severity,count"
  for spec in "today:$REF_DATE:$REF_DATE" \
              "last_7_days:$d7:$REF_DATE" \
              "last_30_days:$d30:$REF_DATE" \
              "month_to_date:$month_start:$REF_DATE" \
              "total:0000-00-00:9999-99-99"; do
    IFS=: read -r name lo hi <<<"$spec"
    for sev in ERROR WARNING INFO; do
      cnt=$(awk -F'\t' -v lo="$lo" -v hi="$hi" -v s="$sev" \
        '$2==s && $1>=lo && $1<=hi {n++} END{print n+0}' "$tmp")
      printf '%s,%s,%s\n' "$name" "$sev" "$cnt"
    done
  done
} > "$OUT"
