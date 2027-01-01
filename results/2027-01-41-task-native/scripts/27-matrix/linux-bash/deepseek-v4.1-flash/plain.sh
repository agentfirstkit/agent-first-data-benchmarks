#!/bin/bash
set -u

if [ "$#" -lt 1 ]; then
  printf 'usage: %s ROOT\n' "$0" >&2
  exit 1
fi

root=$1
if [ -z "$root" ]; then
  exit 1
fi
if [ -L "$root" ] || [ ! -d "$root" ]; then
  exit 1
fi

file="$root/build.yaml"
if [ -L "$file" ] || [ ! -f "$file" ]; then
  exit 1
fi

if ! iconv -f UTF-8 -t UTF-8 < "$file" > /dev/null 2>/dev/null; then
  exit 1
fi
if ! tr -d '\000' < "$file" | cmp -s -- - "$file"; then
  exit 1
fi

size=$(wc -c < "$file" | tr -d '[:space:]')
if [ -z "$size" ] || [ "$size" -eq 0 ]; then
  exit 1
fi

last_byte=$(tail -c 1 -- "$file" | od -An -tu1 | tr -d '[:space:]')
if [ "$last_byte" = "10" ]; then
  has_final_nl=1
else
  has_final_nl=0
fi

if ! awk_prog=$(cat <<'AWK'
function die(msg) {
    printf "build.yaml: %s\n", msg > "/dev/stderr"
    exit 1
}

function hexval(ch,   idx) {
    idx = index("0123456789abcdef", tolower(ch))
    if (idx < 1) return -1
    return idx - 1
}

function utf8(cp,   b1, b2, b3, b4) {
    if (cp < 0 || cp > 1114111 || (cp >= 55296 && cp <= 57343))
        die("invalid unicode value")
    if (cp == 0) die("NUL character is not allowed")
    if (cp < 128)
        return sprintf("%c", cp)
    if (cp < 2048)
        return sprintf("%c%c", 192 + int(cp / 64), 128 + (cp % 64))
    if (cp < 65536)
        return sprintf("%c%c%c", 224 + int(cp / 4096), 128 + int((cp % 4096) / 64), 128 + (cp % 64))
    return sprintf("%c%c%c%c", 240 + int(cp / 262144), 128 + int((cp % 262144) / 4096), 128 + int((cp % 4096) / 64), 128 + (cp % 64))
}

function parseQuoted(l, start,   n, quote, pos, c, val, e, cp, h, i, d, low) {
    n = length(l)
    quote = substr(l, start, 1)
    if (quote != "'" && quote != "\"")
        die("expected a quoted scalar")
    val = ""
    pos = start + 1

    if (quote == "'") {
        while (pos <= n) {
            c = substr(l, pos, 1)
            if (c == "'") {
                if (pos < n && substr(l, pos + 1, 1) == "'") {
                    val = val "'"
                    pos += 2
                    continue
                }
                q_end = pos + 1
                return val
            }
            val = val c
            pos++
        }
        die("unterminated single-quoted scalar")
    }

    while (pos <= n) {
        c = substr(l, pos, 1)
        if (c == "\"") {
            q_end = pos + 1
            return val
        }
        if (c != "\\") {
            val = val c
            pos++
            continue
        }

        pos++
        if (pos > n) die("unterminated escape sequence")
        e = substr(l, pos, 1)

        if (e == "a") val = val sprintf("%c", 7)
        else if (e == "b") val = val sprintf("%c", 8)
        else if (e == "t") val = val sprintf("%c", 9)
        else if (e == "n") val = val sprintf("%c", 10)
        else if (e == "v") val = val sprintf("%c", 11)
        else if (e == "f") val = val sprintf("%c", 12)
        else if (e == "r") val = val sprintf("%c", 13)
        else if (e == "e") val = val sprintf("%c", 27)
        else if (e == " ") val = val " "
        else if (e == "\"") val = val "\""
        else if (e == "/") val = val "/"
        else if (e == "\\") val = val "\\"
        else if (e == "N") val = val utf8(133)
        else if (e == "_") val = val utf8(160)
        else if (e == "L") val = val utf8(8232)
        else if (e == "P") val = val utf8(8233)
        else if (e == "0") die("NUL escape is not allowed")
        else if (e == "x") {
            if (pos + 2 > n) die("short hex escape")
            h = 0
            for (i = 1; i <= 2; i++) {
                d = hexval(substr(l, pos + i, 1))
                if (d < 0) die("invalid hex escape")
                h = h * 16 + d
            }
            pos += 2
            val = val utf8(h)
        } else if (e == "u") {
            if (pos + 4 > n) die("short unicode escape")
            h = 0
            for (i = 1; i <= 4; i++) {
                d = hexval(substr(l, pos + i, 1))
                if (d < 0) die("invalid unicode escape")
                h = h * 16 + d
            }
            if (h >= 55296 && h <= 56319) {
                if (pos + 10 <= n && substr(l, pos + 5, 1) == "\\" && substr(l, pos + 6, 1) == "u") {
                    low = 0
                    for (i = 1; i <= 4; i++) {
                        d = hexval(substr(l, pos + 6 + i, 1))
                        if (d < 0) die("invalid low surrogate escape")
                        low = low * 16 + d
                    }
                    if (low < 56320 || low > 57343) die("invalid surrogate pair")
                    h = 65536 + (h - 55296) * 1024 + (low - 56320)
                    pos += 10
                } else {
                    die("unpaired high surrogate")
                }
            } else {
                pos += 4
            }
            val = val utf8(h)
        } else if (e == "U") {
            if (pos + 8 > n) die("short unicode escape")
            h = 0
            for (i = 1; i <= 8; i++) {
                d = hexval(substr(l, pos + i, 1))
                if (d < 0) die("invalid unicode escape")
                h = h * 16 + d
            }
            pos += 8
            val = val utf8(h)
        } else {
            die("invalid escape sequence")
        }
        pos++
    }
    die("unterminated double-quoted scalar")
}

function validatePlain(s, iskey,   n, i, c, nxt, first, second) {
    if (s == "") die("empty plain scalar")
    n = length(s)
    first = substr(s, 1, 1)
    second = (n >= 2 ? substr(s, 2, 1) : "")

    if (first == "|" || first == ">") die("multiline scalar is not allowed")
    if (first == "&" || first == "*") die("anchor or alias is not allowed")
    if (first == "!") die("tag is not allowed")
    if (first == "%" || first == "@" || first == "`") die("invalid scalar indicator")
    if (first == "[" || first == "]" || first == "{" || first == "}" || first == ",")
        die("flow collection is not allowed")
    if (first == "-" && (second == "" || second == " " || second == "\t"))
        die("sequence is not allowed")
    if (first == "?" && (second == "" || second == " " || second == "\t"))
        die("explicit key is not allowed")
    if (first == ":" && (second == "" || second == " " || second == "\t"))
        die("invalid mapping indicator")
    if (first == "#") die("unexpected comment marker")

    for (i = 1; i <= n; i++) {
        c = substr(s, i, 1)
        if (c == ":") {
            nxt = (i < n ? substr(s, i + 1, 1) : "")
            if (i == n || nxt == " " || nxt == "\t")
                die("colon followed by separation in plain scalar")
        }
    }
}

function checkControls(l,   i, s) {
    for (i = 1; i <= 31; i++) {
        if (i == 9) continue
        s = sprintf("%c", i)
        if (index(l, s) > 0) die("control character in input")
    }
    s = sprintf("%c", 127)
    if (index(l, s) > 0) die("control character in input")
}

function checkMarker(l, marker,   rest, rp, c) {
    rest = substr(l, 4)
    if (rest != "") {
        c = substr(rest, 1, 1)
        if (c != " " && c != "\t" && c != "#") return 0
    }
    rp = 1
    while (rp <= length(rest) && (substr(rest, rp, 1) == " " || substr(rest, rp, 1) == "\t"))
        rp++
    if (rp <= length(rest) && substr(rest, rp, 1) != "#")
        return -1
    return 1
}

function parseEntry(l, startPos,   n, ch, pos, colon, c, nxt, prev, keyStart, keyEnd, key, q, r, cend, prevc, cc, val, kind, valStart, valEnd, has, sawsep) {
    n = length(l)
    ch = substr(l, startPos, 1)

    if (ch == "'" || ch == "\"") {
        key = parseQuoted(l, startPos)
        pos = q_end
        while (pos <= n && (substr(l, pos, 1) == " " || substr(l, pos, 1) == "\t"))
            pos++
        if (pos > n || substr(l, pos, 1) != ":")
            die("expected colon after quoted key")
        colon = pos
        nxt = (colon < n ? substr(l, colon + 1, 1) : "")
        if (!(colon == n || nxt == " " || nxt == "\t"))
            die("invalid separation after colon")
    } else {
        pos = startPos
        colon = 0
        prev = ""
        while (pos <= n) {
            c = substr(l, pos, 1)
            if (c == "#" && (pos == startPos || prev == " " || prev == "\t"))
                die("comment before mapping colon")
            if (c == ":") {
                nxt = (pos < n ? substr(l, pos + 1, 1) : "")
                if (pos == n || nxt == " " || nxt == "\t") {
                    colon = pos
                    break
                }
            }
            prev = c
            pos++
        }
        if (colon == 0) die("missing mapping colon")
        keyStart = startPos
        keyEnd = colon - 1
        while (keyEnd >= keyStart && (substr(l, keyEnd, 1) == " " || substr(l, keyEnd, 1) == "\t"))
            keyEnd--
        if (keyEnd < keyStart) die("empty mapping key")
        key = substr(l, keyStart, keyEnd - keyStart + 1)
        validatePlain(key, 1)
    }

    q = colon + 1
    while (q <= n && (substr(l, q, 1) == " " || substr(l, q, 1) == "\t"))
        q++

    has = 0
    kind = "empty"
    valStart = 0
    valEnd = 0
    val = ""

    if (q <= n && substr(l, q, 1) != "#") {
        has = 1
        c = substr(l, q, 1)
        if (c == "'" || c == "\"") {
            val = parseQuoted(l, q)
            valStart = q
            valEnd = q_end - 1
            kind = (c == "'" ? "single" : "double")
            r = q_end
            sawsep = 0
            while (r <= n && (substr(l, r, 1) == " " || substr(l, r, 1) == "\t")) {
                sawsep = 1
                r++
            }
            if (r <= n) {
                if (substr(l, r, 1) != "#")
                    die("trailing text after quoted scalar")
                if (!sawsep)
                    die("comment is not separated from quoted scalar")
            }
        } else {
            cend = n
            r = q
            prevc = ""
            while (r <= n) {
                cc = substr(l, r, 1)
                if (cc == "#" && (r == q || prevc == " " || prevc == "\t")) {
                    cend = r - 1
                    break
                }
                prevc = cc
                r++
            }
            while (cend >= q && (substr(l, cend, 1) == " " || substr(l, cend, 1) == "\t"))
                cend--
            if (cend < q) die("empty scalar before comment")
            valStart = q
            valEnd = cend
            val = substr(l, q, cend - q + 1)
            kind = "plain"
            validatePlain(val, 0)
        }
    }

    e_key = key
    e_hasInline = has
    e_kind = kind
    e_valStart = valStart
    e_valEnd = valEnd
    e_plain = val
}

function enc(s) {
    return length(s) ":" s
}

function isIntegerTwo(s,   n, sign, i, d, body, prefix, core) {
    n = length(s)
    if (n == 0) return 0
    sign = ""
    if (substr(s, 1, 1) == "+" || substr(s, 1, 1) == "-") {
        sign = substr(s, 1, 1)
        s = substr(s, 2)
        n = length(s)
        if (n == 0) return 0
    }
    if (sign == "-") return 0

    if (substr(s, 1, 2) == "0x" || substr(s, 1, 2) == "0X") {
        core = substr(s, 3)
        if (core == "") return 0
        for (i = 1; i <= length(core); i++) {
            c = substr(core, i, 1)
            if (index("0123456789abcdefABCDEF", c) == 0) return 0
        }
        while (length(core) > 1 && substr(core, 1, 1) == "0") core = substr(core, 2)
        return (tolower(core) == "2")
    }
    if (substr(s, 1, 2) == "0o" || substr(s, 1, 2) == "0O") {
        core = substr(s, 3)
        if (core == "") return 0
        for (i = 1; i <= length(core); i++) {
            c = substr(core, i, 1)
            if (index("01234567", c) == 0) return 0
        }
        while (length(core) > 1 && substr(core, 1, 1) == "0") core = substr(core, 2)
        return (core == "2")
    }
    if (substr(s, 1, 2) == "0b" || substr(s, 1, 2) == "0B") {
        core = substr(s, 3)
        if (core == "") return 0
        for (i = 1; i <= length(core); i++) {
            c = substr(core, i, 1)
            if (c != "0" && c != "1") return 0
        }
        while (length(core) > 1 && substr(core, 1, 1) == "0") core = substr(core, 2)
        return (core == "10")
    }

    for (i = 1; i <= length(s); i++) {
        d = substr(s, i, 1)
        if (index("0123456789", d) == 0) return 0
    }
    while (length(s) > 1 && substr(s, 1, 1) == "0") s = substr(s, 2)
    return (s == "2")
}

function parseAll(   i, rawLine, line, off, n, p, ind, c, marker, res, topId, topInd, id, cur, key, fullPath, seenId, tok) {
    sp = 0
    frameCount = 0
    docStarted = 0
    endedDoc = 0
    targetFound = 0

    for (i = 1; i <= nrec; i++) {
        rawLine = raw[i]
        line = rawLine
        off = 0

        if ((i < nrec || has_final_nl == 1) && length(line) > 0 && substr(line, length(line), 1) == "\r")
            line = substr(line, 1, length(line) - 1)

        if (i == 1 && length(line) >= 3) {
            if (substr(line, 1, 3) == sprintf("%c%c%c", 239, 187, 191)) {
                line = substr(line, 4)
                off = 3
            }
        }

        checkControls(line)
        curOff = off
        curLineNo = i
        n = length(line)

        p = 1
        while (p <= n && substr(line, p, 1) == " ")
            p++
        ind = p - 1

        if (p > n)
            continue
        c = substr(line, p, 1)
        if (c == "\t")
            die("tab used for indentation")
        if (c == "#")
            continue

        if (ind == 0 && (substr(line, 1, 3) == "---" || substr(line, 1, 3) == "...")) {
            marker = substr(line, 1, 3)
            res = checkMarker(line, marker)
            if (res == -1)
                die("malformed document marker")
            if (res == 1) {
                if (marker == "---") {
                    if (endedDoc || sp > 0 || docStarted)
                        die("unexpected document start")
                    docStarted = 1
                } else {
                    if (sp == 0 || endedDoc)
                        die("unexpected document end")
                    endedDoc = 1
                }
                continue
            }
        }

        if (endedDoc)
            die("content after document end")

        if (sp == 0) {
            if (docStarted && ind != 0)
                die("invalid root indentation")
            sp = 1
            frameCount = 1
            id = frameCount
            frameIndent[id] = ind
            framePath[id] = ""
            frameLastHasInline[id] = -1
            frameLastKey[id] = ""
            stack[1] = id
        } else {
            topId = stack[sp]
            topInd = frameIndent[topId]
            if (ind > topInd) {
                if (frameLastHasInline[topId] != 0)
                    die("unexpected indentation or multiline scalar")
                sp++
                frameCount++
                id = frameCount
                frameIndent[id] = ind
                framePath[id] = framePath[topId] enc(frameLastKey[topId])
                frameLastHasInline[id] = -1
                frameLastKey[id] = ""
                stack[sp] = id
            } else if (ind < topInd) {
                while (sp > 0 && frameIndent[stack[sp]] > ind)
                    sp--
                if (sp == 0)
                    die("invalid dedentation")
                if (frameIndent[stack[sp]] != ind)
                    die("invalid indentation level")
            }
        }

        cur = stack[sp]
        parseEntry(line, p)

        key = e_key
        if (key == "")
            die("empty mapping key")

        seenId = cur SUBSEP length(key) ":" key
        if (seenId in seen)
            die("duplicate mapping key")
        seen[seenId] = 1

        frameLastKey[cur] = key
        frameLastHasInline[cur] = (e_hasInline ? 1 : 0)

        fullPath = framePath[cur] enc(key)
        if (fullPath == targetPath) {
            if (targetFound)
                die("duplicate target path")
            if (!e_hasInline || e_kind != "plain")
                die("target value is not an unquoted integer")
            tok = e_plain
            if (!isIntegerTwo(tok))
                die("target value is not integer 2")
            if (substr(tok, length(tok), 1) == "2")
                replacement = "3"
            else if (substr(tok, length(tok), 1) == "0")
                replacement = "1"
            else
                die("unsupported integer spelling")
            targetFound = 1
            targetLine = i
            targetStart = e_valEnd + curOff
            targetEnd = targetStart
        }
    }
}

{
    raw[NR] = $0
    nrec = NR
}

END {
    has_final_nl = has_final_nl + 0
    targetPath = enc("jobs") enc("test") enc("strategy") enc("matrix") enc("retry")
    parseAll()
    if (!targetFound) {
        printf "build.yaml: missing jobs.test.strategy.matrix.retry\n" > "/dev/stderr"
        exit 1
    }
    if (mode == "check")
        exit 0
    if (mode != "write")
        exit 1

    for (i = 1; i <= nrec; i++) {
        if (i == targetLine) {
            r = raw[i]
            printf "%s%s%s", substr(r, 1, targetStart - 1), replacement, substr(r, targetEnd + 1)
        } else {
            printf "%s", raw[i]
        }
        if (i < nrec || has_final_nl == 1)
            printf "\n"
    }
}
AWK
); then
  exit 1
fi

if ! awk -v mode=check -v has_final_nl="$has_final_nl" "$awk_prog" < "$file" > /dev/null; then
  exit 1
fi

tmp=""
cleanup() {
  if [ -n "${tmp:-}" ]; then
    if [ -e "$tmp" ] || [ -L "$tmp" ]; then
      rm -f -- "$tmp" 2>/dev/null || true
    fi
  fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

if ! tmp=$(mktemp -- "$root/.build.yaml.XXXXXX"); then
  tmp=""
  exit 1
fi

if ! awk -v mode=write -v has_final_nl="$has_final_nl" "$awk_prog" < "$file" > "$tmp"; then
  exit 1
fi

if ! chmod --reference="$file" -- "$tmp"; then
  exit 1
fi

if ! mv -f -- "$tmp" "$file"; then
  exit 1
fi

tmp=""
exit 0
