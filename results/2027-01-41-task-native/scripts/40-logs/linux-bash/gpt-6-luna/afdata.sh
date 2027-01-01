#!/bin/bash
set -u

logs_dir=/app/logs
output_file=/app/summary.csv
reference_date=2025-08-12
last_7_start=2025-08-06
last_30_start=2025-07-14
month_start=2025-08-01
severities=(ERROR WARNING INFO)
periods=(today last_7_days last_30_days month_to_date total)

declare -A counts
for period in "${periods[@]}"; do
  for severity in "${severities[@]}"; do
    counts["$period,$severity"]=0
  done
done

shopt -s nullglob
files=("$logs_dir"/*.log)
if ((${#files[@]} == 0)); then
  printf 'No log files found in %s\n' "$logs_dir" >&2
  exit 1
fi

for file in "${files[@]}"; do
  filename=${file##*/}
  log_date=${filename:0:10}

  for severity in "${severities[@]}"; do
    if ! result=$(afdata text find "$file" --text "[$severity]" --output plain); then
      printf 'Failed to count %s in %s\n' "$severity" "$file" >&2
      exit 1
    fi
    if [[ $result =~ result\.match_count=([0-9]+) ]]; then
      count=${BASH_REMATCH[1]}
    else
      printf 'Could not read afdata count for %s in %s\n' "$severity" "$file" >&2
      exit 1
    fi

    counts["total,$severity"]=$((counts["total,$severity"] + count))
    if [[ $log_date == "$reference_date" ]]; then
      counts["today,$severity"]=$((counts["today,$severity"] + count))
    fi
    if [[ $log_date < "$reference_date" || $log_date == "$reference_date" ]]; then
      if [[ $log_date > "$last_7_start" || $log_date == "$last_7_start" ]]; then
        counts["last_7_days,$severity"]=$((counts["last_7_days,$severity"] + count))
      fi
      if [[ $log_date > "$last_30_start" || $log_date == "$last_30_start" ]]; then
        counts["last_30_days,$severity"]=$((counts["last_30_days,$severity"] + count))
      fi
      if [[ $log_date > "$month_start" || $log_date == "$month_start" ]]; then
        counts["month_to_date,$severity"]=$((counts["month_to_date,$severity"] + count))
      fi
    fi
  done
done

{
  printf 'period,severity,count\n'
  for period in "${periods[@]}"; do
    for severity in "${severities[@]}"; do
      printf '%s,%s,%s\n' "$period" "$severity" "${counts["$period,$severity"]}"
    done
  done
} > "$output_file"
