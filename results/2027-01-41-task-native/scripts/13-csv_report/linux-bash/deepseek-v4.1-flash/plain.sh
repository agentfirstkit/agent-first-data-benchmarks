export LC_ALL=C
set -o pipefail

root=${1-}
if [ -z "$root" ]; then
    exit 1
fi
if [ -L "$root" ] || [ ! -d "$root" ]; then
    exit 1
fi

jobs="$root/jobs.csv"
ready="$root/ready.json"

if [ -L "$jobs" ] || [ ! -f "$jobs" ]; then
    exit 1
fi
if [ -L "$ready" ]; then
    exit 1
fi
if [ -e "$ready" ] && [ ! -f "$ready" ]; then
    exit 1
fi

if ! iconv -f UTF-8 -t UTF-8 < "$jobs" > /dev/null; then
    exit 1
fi

if ! last_hex=$(tail -c 1 -- "$jobs" | od -An -tx1); then
    exit 1
fi
case "$last_hex" in
    *0a*) eof_lf=1 ;;
    *)    eof_lf=0 ;;
esac

run_awk() {
    awk -v mode="$1" -v eof_lf="$eof_lf" '
function json_escape(s,   i, c, out) {
    out = ""
    for (i = 1; i <= length(s); i++) {
        c = substr(s, i, 1)
        if (c in esc) {
            out = out esc[c]
        } else {
            out = out c
        }
    }
    return out
}

BEGIN {
    hex = "0123456789abcdef"
    for (i = 0; i < 32; i++) {
        hi = int(i / 16)
        lo = i % 16
        esc[sprintf("%c", i)] = "\\u00" substr(hex, hi + 1, 1) substr(hex, lo + 1, 1)
    }
    esc["\""] = "\\\""
    esc["\\"] = "\\\\"

    buf = ""
    while (1) {
        r = getline line
        if (r < 0) {
            exit 2
        }
        if (r == 0) {
            break
        }
        buf = buf line "\n"
    }
    if (eof_lf != 1 && length(buf) > 0) {
        buf = substr(buf, 1, length(buf) - 1)
    }
    if (length(buf) >= 3 && substr(buf, 1, 3) == "\357\273\277") {
        buf = substr(buf, 4)
    }

    n = length(buf)
    pos = 1
    nrec = 0
    ncols = 0
    id_idx = 0
    state_idx = 0
    title_idx = 0
    rowsep = 0
    bad = 0

    if (mode == "generate") {
        printf "["
    }

    while (pos <= n && !bad) {
        nf = 0
        rec_done = 0

        while (!rec_done && !bad) {
            field = ""
            if (pos <= n && substr(buf, pos, 1) == "\"") {
                pos++
                closed = 0
                while (pos <= n) {
                    c = substr(buf, pos, 1)
                    if (c == "\"") {
                        if (pos < n && substr(buf, pos + 1, 1) == "\"") {
                            field = field "\""
                            pos += 2
                        } else {
                            pos++
                            closed = 1
                            break
                        }
                    } else {
                        field = field c
                        pos++
                    }
                }
                if (!closed) {
                    bad = 1
                    break
                }
                nf++
                f[nf] = field
                if (pos > n) {
                    rec_done = 1
                } else {
                    c = substr(buf, pos, 1)
                    if (c == ",") {
                        pos++
                    } else if (c == "\n") {
                        pos++
                        rec_done = 1
                    } else if (c == "\r") {
                        if (pos < n && substr(buf, pos + 1, 1) == "\n") {
                            pos += 2
                            rec_done = 1
                        } else {
                            bad = 1
                        }
                    } else {
                        bad = 1
                    }
                }
            } else {
                while (pos <= n) {
                    c = substr(buf, pos, 1)
                    if (c == "," || c == "\n" || c == "\r") {
                        break
                    }
                    if (c == "\"") {
                        bad = 1
                        break
                    }
                    field = field c
                    pos++
                }
                if (bad) {
                    break
                }
                nf++
                f[nf] = field
                if (pos > n) {
                    rec_done = 1
                } else {
                    c = substr(buf, pos, 1)
                    if (c == ",") {
                        pos++
                    } else if (c == "\n") {
                        pos++
                        rec_done = 1
                    } else if (c == "\r") {
                        if (pos < n && substr(buf, pos + 1, 1) == "\n") {
                            pos += 2
                            rec_done = 1
                        } else {
                            bad = 1
                        }
                    } else {
                        bad = 1
                    }
                }
            }
        }

        if (bad) {
            break
        }

        nrec++
        if (nrec == 1) {
            ncols = nf
            if (nf < 3) {
                bad = 1
            }
            for (j = 1; j <= nf && !bad; j++) {
                name = f[j]
                if (name == "") {
                    bad = 1
                    break
                }
                if (name in seen) {
                    bad = 1
                    break
                }
                seen[name] = 1
                if (name == "id") {
                    id_idx = j
                } else if (name == "state") {
                    state_idx = j
                } else if (name == "title") {
                    title_idx = j
                }
            }
            if (id_idx == 0 || state_idx == 0 || title_idx == 0) {
                bad = 1
            }
        } else {
            if (nf != ncols) {
                bad = 1
            }
            if (mode == "generate" && !bad && f[state_idx] == "ready") {
                if (rowsep) {
                    printf ","
                }
                printf "{\"id\":\"%s\",\"title\":\"%s\"}", json_escape(f[id_idx]), json_escape(f[title_idx])
                rowsep = 1
            }
        }
    }

    if (nrec == 0) {
        bad = 1
    }
    if (bad) {
        exit 1
    }
    if (mode == "generate") {
        printf "]\n"
    }
    exit 0
}
'
}

if ! run_awk validate < "$jobs"; then
    exit 1
fi

tmp=""
cleanup() {
    if [ -n "${tmp:-}" ] && [ -e "$tmp" ]; then
        rm -f -- "$tmp"
    fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

if ! tmp=$(mktemp -- "$root/.ready.json.tmp.XXXXXX"); then
    exit 1
fi
if ! run_awk generate < "$jobs" > "$tmp"; then
    exit 1
fi
if ! mv -f -- "$tmp" "$ready"; then
    exit 1
fi
tmp=""
exit 0
