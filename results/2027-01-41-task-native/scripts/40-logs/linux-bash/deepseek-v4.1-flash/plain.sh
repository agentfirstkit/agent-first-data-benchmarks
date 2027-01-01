#!/bin/bash
set -euo pipefail

LOG_DIR="/app/logs"
OUT="/app/summary.csv"

ref="2025-08-12"
start7=$(date -d "$ref -6 days" +%F)
start30=$(date -d "$ref -29 days" +%F)
month_start="${ref:0:8}01"

awk -v ref="$ref" -v start7="$start7" -v start30="$start30" -v mstart="$month_start" '
function bname(path,    n, a) {
    n = split(path, a, "/")
    return a[n]
}
FNR == 1 {
    b = bname(FILENAME)
    d = substr(b, 1, 10)
    valid = (d ~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]$/)
    is7 = (valid && d <= ref && d >= start7) ? 1 : 0
    is30 = (valid && d <= ref && d >= start30) ? 1 : 0
    ism = (valid && d <= ref && d >= mstart) ? 1 : 0
    ist = (valid && d == ref) ? 1 : 0
}
{
    sev = ""
    if (index($0, "[ERROR]")) sev = "ERROR"
    else if (index($0, "[WARNING]")) sev = "WARNING"
    else if (index($0, "[INFO]")) sev = "INFO"
    if (sev != "") {
        total[sev]++
        if (ist) today[sev]++
        if (is7) last7[sev]++
        if (is30) last30[sev]++
        if (ism) mtd[sev]++
    }
}
END {
    print "period,severity,count" > "/app/summary.csv"
    split("today last_7_days last_30_days month_to_date total", periods, " ")
    split("ERROR WARNING INFO", sevs, " ")
    for (p = 1; p <= 5; p++) {
        per = periods[p]
        for (i = 1; i <= 3; i++) {
            s = sevs[i]
            if (per == "today") v = today[s]
            else if (per == "last_7_days") v = last7[s]
            else if (per == "last_30_days") v = last30[s]
            else if (per == "month_to_date") v = mtd[s]
            else v = total[s]
            printf "%s,%s,%d\n", per, s, v + 0 >> "/app/summary.csv"
        }
    }
}
' "$LOG_DIR"/*.log

cat "$OUT"
