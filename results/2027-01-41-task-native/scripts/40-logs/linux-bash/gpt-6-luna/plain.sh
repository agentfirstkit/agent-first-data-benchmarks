#!/bin/bash
set -euo pipefail

shopt -s nullglob
logs=(/app/logs/*.log)

awk '
function add(period, severity) {
    counts[period, severity]++
}
{
    filename = FILENAME
    sub(/^.*\//, "", filename)
    day = substr(filename, 1, 10)

    if ($0 ~ /\[ERROR\]/) {
        add("total", "ERROR")
        if (day == "2025-08-12") add("today", "ERROR")
        if (day >= "2025-08-06" && day <= "2025-08-12") add("last_7_days", "ERROR")
        if (day >= "2025-07-14" && day <= "2025-08-12") add("last_30_days", "ERROR")
        if (day >= "2025-08-01" && day <= "2025-08-12") add("month_to_date", "ERROR")
    }
    if ($0 ~ /\[WARNING\]/) {
        add("total", "WARNING")
        if (day == "2025-08-12") add("today", "WARNING")
        if (day >= "2025-08-06" && day <= "2025-08-12") add("last_7_days", "WARNING")
        if (day >= "2025-07-14" && day <= "2025-08-12") add("last_30_days", "WARNING")
        if (day >= "2025-08-01" && day <= "2025-08-12") add("month_to_date", "WARNING")
    }
    if ($0 ~ /\[INFO\]/) {
        add("total", "INFO")
        if (day == "2025-08-12") add("today", "INFO")
        if (day >= "2025-08-06" && day <= "2025-08-12") add("last_7_days", "INFO")
        if (day >= "2025-07-14" && day <= "2025-08-12") add("last_30_days", "INFO")
        if (day >= "2025-08-01" && day <= "2025-08-12") add("month_to_date", "INFO")
    }
}
END {
    print "period,severity,count"
    periods[1] = "today"
    periods[2] = "last_7_days"
    periods[3] = "last_30_days"
    periods[4] = "month_to_date"
    periods[5] = "total"
    severities[1] = "ERROR"
    severities[2] = "WARNING"
    severities[3] = "INFO"
    for (i = 1; i <= 5; i++) {
        for (j = 1; j <= 3; j++) {
            key = periods[i] SUBSEP severities[j]
            printf "%s,%s,%d\n", periods[i], severities[j], counts[key] + 0
        }
    }
}
' "${logs[@]}" > /app/summary.csv
