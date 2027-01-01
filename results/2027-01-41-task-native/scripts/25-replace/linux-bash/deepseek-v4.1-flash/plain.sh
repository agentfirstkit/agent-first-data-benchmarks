set -o pipefail

fail() {
    printf '%s\n' "$1" >&2
    exit 1
}

if [ "$#" -ne 3 ]; then
    fail "usage: solution.sh ROOT OLD NEW"
fi

ROOT=$1
OLD=$2
NEW=$3

if [ -z "$ROOT" ]; then
    fail "ROOT must be nonempty"
fi
if [ -z "$OLD" ]; then
    fail "OLD must be nonempty"
fi

if [ ! -e "$ROOT" ] || [ -L "$ROOT" ] || [ ! -d "$ROOT" ]; then
    fail "ROOT must be an existing directory"
fi

notes="$ROOT/notes.txt"
if [ ! -e "$notes" ] || [ -L "$notes" ] || [ ! -f "$notes" ]; then
    fail "notes.txt must be an existing regular file"
fi

# Validate the file before doing any work.
if ! iconv -f UTF-8 -t UTF-8 < "$notes" > /dev/null; then
    fail "notes.txt is not valid UTF-8"
fi

# The literal old/new values must also be valid UTF-8.
if ! printf '%s' "$OLD" | iconv -f UTF-8 -t UTF-8 > /dev/null; then
    fail "OLD is not valid UTF-8"
fi
if ! printf '%s' "$NEW" | iconv -f UTF-8 -t UTF-8 > /dev/null; then
    fail "NEW is not valid UTF-8"
fi

if ! old_dec=$(printf '%s' "$OLD" | od -An -v -tu1); then
    fail "failed to encode OLD"
fi
if ! new_dec=$(printf '%s' "$NEW" | od -An -v -tu1); then
    fail "failed to encode NEW"
fi

if ! encoded=$(od -An -v -tu1 -- "$notes" | LC_ALL=C awk -v old_bytes="$old_dec" -v new_bytes="$new_dec" '
function parse_bytes(s, a,    i, c, num, in_num, cnt, L) {
    L = length(s)
    num = 0
    in_num = 0
    cnt = 0
    for (i = 1; i <= L; i++) {
        c = substr(s, i, 1)
        if (c >= "0" && c <= "9") {
            num = num * 10 + (c + 0)
            in_num = 1
        } else if (in_num) {
            a[++cnt] = num
            num = 0
            in_num = 0
        }
    }
    if (in_num) {
        a[++cnt] = num
    }
    return cnt
}

BEGIN {
    m = parse_bytes(old_bytes, pat)
    k = parse_bytes(new_bytes, rep)
    n = 0
}

{
    for (i = 1; i <= NF; i++) {
        data[n++] = $i + 0
    }
}

END {
    if (m < 1) {
        exit 2
    }

    # KMP prefix function for the old byte sequence.
    pi[1] = 0
    q = 0
    for (i = 2; i <= m; i++) {
        while (q > 0 && pat[q + 1] != pat[i]) {
            q = pi[q]
        }
        if (pat[q + 1] == pat[i]) {
            q++
        }
        pi[i] = q
    }

    # Find all occurrences, including overlapping ones.
    q = 0
    count = 0
    first = -1
    for (i = 1; i <= n; i++) {
        b = data[i - 1]
        while (q > 0 && pat[q + 1] != b) {
            q = pi[q]
        }
        if (pat[q + 1] == b) {
            q++
        }
        if (q == m) {
            count++
            if (count == 1) {
                first = i - m
            } else {
                exit 3
            }
            q = pi[q]
        }
    }

    if (count != 1) {
        exit 4
    }

    for (i = 0; i < first; i++) {
        printf "\\x%02x", data[i]
    }
    for (i = 1; i <= k; i++) {
        printf "\\x%02x", rep[i] + 0
    }
    for (i = first + m; i < n; i++) {
        printf "\\x%02x", data[i]
    }
    exit 0
}
'); then
    fail "no unique occurrence found or replacement failed"
fi

if ! printf '%b' "$encoded" > "$notes"; then
    fail "failed to update notes.txt"
fi

exit 0
