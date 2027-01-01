#!/bin/bash
# Summarize ERROR/WARNING/INFO counts from /app/logs into /app/summary.csv.
# Reference date: 2025-08-12. DEBUG lines are excluded.
set -euo pipefail

LOG_DIR=/app/logs
OUT=/app/summary.csv
TODAY=2025-08-12

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
rows="$work/rows.csv"

# Extract "timestamp,severity" rows (RFC 3339) from every log line with a
# recognised level; this is the only text processing step.
{
  printf 'ts,severity\n'
  awk '{
    if (match($0, /^[0-9-]+ [0-9:]+ \[(ERROR|WARNING|INFO)\] /)) {
      ts = substr($0, 1, 10) "T" substr($0, 12, 8) "Z"
      sev = substr($0, 22)
      sub(/\].*/, "", sev)
      print ts "," sev
    }
  }' "$LOG_DIR"/*.log
} > "$rows"

# Date window helper: count rows with ts in [start, end) grouped by severity.
# Output: "severity count" lines.
count_window() {
  local start=$1 end=$2
  afdata summarize "$rows" \
    --where /ts --after-rfc3339 "$start" \
    --where /ts --before-rfc3339 "$end" \
    --group-by /severity --raw --to csv
}

# Total (no date filter).
count_all() {
  afdata summarize "$rows" --group-by /severity --raw --to csv
}

# Build the per-period outputs in order.
emit() {
  local period=$1 csv=$2 sev n
  for sev in ERROR WARNING INFO; do
    n=$(awk -F, -v s="$sev" 'NR>1 && $1==s {print $2; found=1} END{if(!found) print 0}' <<<"$csv")
    printf '%s,%s,%s\n' "$period" "$sev" "$n"
  done
}

{
  printf 'period,severity,count\n'
  emit today "$(count_window 2025-08-12T00:00:00Z 2025-08-13T00:00:00Z)"
  emit last_7_days "$(count_window 2025-08-06T00:00:00Z 2025-08-13T00:00:00Z)"
  emit last_30_days "$(count_window 2025-07-14T00:00:00Z 2025-08-13T00:00:00Z)"
  emit month_to_date "$(count_window 2025-08-01T00:00:00Z 2025-08-13T00:00:00Z)"
  emit total "$(count_all)"
} > "$OUT"

cat "$OUT"
