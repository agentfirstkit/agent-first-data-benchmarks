#!/bin/zsh -f

setopt pipefail

fail() {
  print -u2 -- "$1"
  exit 1
}

if [[ $# -ne 1 ]]; then
  fail "usage: solution.zsh ROOT"
fi

root="$1"
[[ -n "$root" ]] || fail "empty ROOT"

rootdir="$root"
while [[ "$rootdir" != "/" && "$rootdir" == */ ]]; do
  rootdir="${rootdir%/}"
done

[[ -d "$rootdir" ]] || fail "ROOT is not a directory"
[[ ! -L "$rootdir" ]] || fail "ROOT is a symlink"

if [[ "$rootdir" == "/" ]]; then
  file="/ticket.json"
else
  file="$rootdir/ticket.json"
fi

[[ -f "$file" ]] || fail "ticket.json is missing or not a regular file"
[[ ! -L "$file" ]] || fail "ticket.json is a symlink"
[[ -r "$file" && -w "$file" ]] || fail "ticket.json is not readable and writable"

nlink=$(LC_ALL=C ls -ld -- "$file" | awk '{ print $2 }') || fail "cannot inspect ticket.json"
[[ "$nlink" == "1" ]] || fail "ticket.json has multiple links"

bytes=$(LC_ALL=C wc -c < "$file") || fail "cannot read ticket.json"
nonul=$(LC_ALL=C tr -d '\000' < "$file" | LC_ALL=C wc -c) || fail "cannot read ticket.json"
[[ "$bytes" -eq "$nonul" ]] || fail "ticket.json contains a NUL byte"

new=$(
  LC_ALL=C awk '
function die(msg) {
  print "ticket.json: " msg > "/dev/stderr"
  exit 1
}

function skip_ws(   c) {
  while (p <= n) {
    c = substr(s, p, 1)
    if (c == " " || c == "\t" || c == "\n" || c == "\r") {
      p++
    } else {
      break
    }
  }
}

function parse_hex4(   i, c, v, d) {
  v = 0
  for (i = 0; i < 4; i++) {
    if (p > n) die("truncated unicode escape")
    c = substr(s, p, 1)
    if (c >= "0" && c <= "9") {
      d = byteval[c] - 48
    } else if (c >= "A" && c <= "F") {
      d = byteval[c] - 55
    } else if (c >= "a" && c <= "f") {
      d = byteval[c] - 87
    } else {
      die("invalid unicode escape digit")
    }
    v = v * 16 + d
    p++
  }
  return v
}

function parse_string(   start, c, b, b2, b3, b4, cp, esc, lo, canon) {
  start = p
  if (p > n || substr(s, p, 1) != "\"") die("expected string")
  p++
  canon = ""

  while (1) {
    if (p > n) die("unterminated string")
    c = substr(s, p, 1)

    if (c == "\"") {
      p++
      break
    }

    if (c == "\\") {
      p++
      if (p > n) die("unterminated escape")
      esc = substr(s, p, 1)
      if (esc == "\"") {
        canon = canon sprintf("%06X", 34)
        p++
      } else if (esc == "\\") {
        canon = canon sprintf("%06X", 92)
        p++
      } else if (esc == "/") {
        canon = canon sprintf("%06X", 47)
        p++
      } else if (esc == "b") {
        canon = canon sprintf("%06X", 8)
        p++
      } else if (esc == "f") {
        canon = canon sprintf("%06X", 12)
        p++
      } else if (esc == "n") {
        canon = canon sprintf("%06X", 10)
        p++
      } else if (esc == "r") {
        canon = canon sprintf("%06X", 13)
        p++
      } else if (esc == "t") {
        canon = canon sprintf("%06X", 9)
        p++
      } else if (esc == "u") {
        p++
        cp = parse_hex4()
        if (cp >= 55296 && cp <= 56319) {
          if (p + 1 > n || substr(s, p, 1) != "\\" || substr(s, p + 1, 1) != "u") {
            die("unpaired high surrogate")
          }
          p += 2
          lo = parse_hex4()
          if (lo < 56320 || lo > 57343) die("invalid low surrogate")
          cp = 65536 + (cp - 55296) * 1024 + (lo - 56320)
        } else if (cp >= 56320 && cp <= 57343) {
          die("unpaired low surrogate")
        }
        canon = canon sprintf("%06X", cp)
      } else {
        die("invalid escape")
      }
      continue
    }

    b = byteval[c]
    if (b == "") die("invalid byte in string")
    if (b < 32) die("unescaped control character")

    if (b < 128) {
      canon = canon sprintf("%06X", b)
      p++
    } else if (b >= 194 && b <= 223) {
      if (p + 1 > n) die("truncated utf8")
      b2 = byteval[substr(s, p + 1, 1)]
      if (b2 == "" || b2 < 128 || b2 > 191) die("invalid utf8")
      cp = (b - 192) * 64 + (b2 - 128)
      canon = canon sprintf("%06X", cp)
      p += 2
    } else if (b >= 224 && b <= 239) {
      if (p + 2 > n) die("truncated utf8")
      b2 = byteval[substr(s, p + 1, 1)]
      b3 = byteval[substr(s, p + 2, 1)]
      if (b2 == "" || b3 == "" || b2 < 128 || b2 > 191 || b3 < 128 || b3 > 191) {
        die("invalid utf8")
      }
      if (b == 224 && b2 < 160) die("overlong utf8")
      if (b == 237 && b2 > 159) die("surrogate in utf8")
      cp = (b - 224) * 4096 + (b2 - 128) * 64 + (b3 - 128)
      canon = canon sprintf("%06X", cp)
      p += 3
    } else if (b >= 240 && b <= 244) {
      if (p + 3 > n) die("truncated utf8")
      b2 = byteval[substr(s, p + 1, 1)]
      b3 = byteval[substr(s, p + 2, 1)]
      b4 = byteval[substr(s, p + 3, 1)]
      if (b2 == "" || b3 == "" || b4 == "" || b2 < 128 || b2 > 191 || b3 < 128 || b3 > 191 || b4 < 128 || b4 > 191) {
        die("invalid utf8")
      }
      if (b == 240 && b2 < 144) die("overlong utf8")
      if (b == 244 && b2 > 143) die("out of range utf8")
      cp = (b - 240) * 262144 + (b2 - 128) * 4096 + (b3 - 128) * 64 + (b4 - 128)
      canon = canon sprintf("%06X", cp)
      p += 4
    } else {
      die("invalid utf8 lead")
    }
  }

  str_raw = substr(s, start, p - start)
  str_canon = canon
}

function parse_literal(w,   m) {
  m = length(w)
  if (p + m - 1 > n || substr(s, p, m) != w) die("invalid literal")
  p += m
}

function parse_number(   c) {
  if (substr(s, p, 1) == "-") p++
  if (p > n) die("invalid number")
  c = substr(s, p, 1)
  if (c == "0") {
    p++
  } else if (c >= "1" && c <= "9") {
    p++
    while (p <= n && substr(s, p, 1) >= "0" && substr(s, p, 1) <= "9") p++
  } else {
    die("invalid number")
  }

  if (p <= n && substr(s, p, 1) == ".") {
    p++
    if (p > n || substr(s, p, 1) < "0" || substr(s, p, 1) > "9") die("invalid fraction")
    while (p <= n && substr(s, p, 1) >= "0" && substr(s, p, 1) <= "9") p++
  }

  if (p <= n && (substr(s, p, 1) == "e" || substr(s, p, 1) == "E")) {
    p++
    if (p <= n && (substr(s, p, 1) == "+" || substr(s, p, 1) == "-")) p++
    if (p > n || substr(s, p, 1) < "0" || substr(s, p, 1) > "9") die("invalid exponent")
    while (p <= n && substr(s, p, 1) >= "0" && substr(s, p, 1) <= "9") p++
  }
}

function parse_value(   c, cnt, st) {
  skip_ws()
  if (p > n) die("unexpected end of input")
  st = p
  c = substr(s, p, 1)

  if (c == "{") {
    cnt = parse_object()
    last_start = st
    last_type = "object"
    last_canon = ""
    last_count = cnt
    last_end = p - 1
    return
  }
  if (c == "[") {
    cnt = parse_array()
    last_start = st
    last_type = "array"
    last_canon = ""
    last_count = cnt
    last_end = p - 1
    return
  }
  if (c == "\"") {
    parse_string()
    last_start = st
    last_type = "string"
    last_canon = str_canon
    last_count = 0
    last_end = p - 1
    return
  }
  if (c == "t") {
    parse_literal("true")
    last_start = st
    last_type = "true"
    last_canon = ""
    last_count = 0
    last_end = p - 1
    return
  }
  if (c == "f") {
    parse_literal("false")
    last_start = st
    last_type = "false"
    last_canon = ""
    last_count = 0
    last_end = p - 1
    return
  }
  if (c == "n") {
    parse_literal("null")
    last_start = st
    last_type = "null"
    last_canon = ""
    last_count = 0
    last_end = p - 1
    return
  }
  if (c == "-" || (c >= "0" && c <= "9")) {
    parse_number()
    last_start = st
    last_type = "number"
    last_canon = ""
    last_count = 0
    last_end = p - 1
    return
  }
  die("invalid value")
}

function parse_object(   oid, c, key_canon, count) {
  p++
  oid = ++obj_counter
  count = 0
  skip_ws()
  if (p <= n && substr(s, p, 1) == "}") {
    p++
    return 0
  }

  while (1) {
    skip_ws()
    if (p > n || substr(s, p, 1) != "\"") die("expected key string")
    parse_string()
    key_canon = str_canon
    if ((oid, key_canon) in seen) die("duplicate key")
    seen[oid, key_canon] = 1

    skip_ws()
    if (p > n || substr(s, p, 1) != ":") die("expected colon")
    p++

    parse_value()
    count++

    skip_ws()
    if (p > n) die("unexpected end of object")
    c = substr(s, p, 1)
    if (c == ",") {
      p++
      continue
    }
    if (c == "}") {
      p++
      break
    }
    die("expected comma or closing brace")
  }
  return count
}

function parse_array(   c, count) {
  p++
  count = 0
  skip_ws()
  if (p <= n && substr(s, p, 1) == "]") {
    p++
    return 0
  }

  while (1) {
    parse_value()
    count++

    skip_ws()
    if (p > n) die("unexpected end of array")
    c = substr(s, p, 1)
    if (c == ",") {
      p++
      continue
    }
    if (c == "]") {
      p++
      break
    }
    die("expected comma or closing bracket")
  }
  return count
}

function parse_root(   i, c, oid, key_raw, key_canon, val_start, val_end, sep, v, raw, L, kc) {
  skip_ws()
  if (p > n || substr(s, p, 1) != "{") die("top-level must be an object")
  p++
  oid = ++obj_counter
  mcount = 0
  skip_ws()

  if (p <= n && substr(s, p, 1) == "}") {
    p++
  } else {
    while (1) {
      skip_ws()
      if (p > n || substr(s, p, 1) != "\"") die("expected key string")
      parse_string()
      key_raw = str_raw
      key_canon = str_canon
      if ((oid, key_canon) in seen) die("duplicate key")
      seen[oid, key_canon] = 1

      skip_ws()
      if (p > n || substr(s, p, 1) != ":") die("expected colon")
      p++

      parse_value()
      val_start = last_start
      val_end = last_end
      mcount++
      m_key_raw[mcount] = key_raw
      m_key_canon[mcount] = key_canon
      m_val_raw[mcount] = substr(s, val_start, val_end - val_start + 1)
      m_val_type[mcount] = last_type
      m_val_canon[mcount] = last_canon
      m_val_count[mcount] = last_count

      skip_ws()
      if (p > n) die("unexpected end of object")
      c = substr(s, p, 1)
      if (c == ",") {
        p++
        continue
      }
      if (c == "}") {
        p++
        break
      }
      die("expected comma or closing brace")
    }
  }

  skip_ws()
  if (p <= n) die("trailing data after object")

  has_approved = 0
  has_state = 0
  has_history = 0
  for (i = 1; i <= mcount; i++) {
    kc = m_key_canon[i]
    if (kc == canon_approved) {
      has_approved = 1
      if (m_val_type[i] != "true") die("approved must be boolean true")
    } else if (kc == canon_state) {
      has_state = 1
      if (m_val_type[i] != "string") die("state must be a string")
      if (m_val_canon[i] != canon_ready) die("state must equal ready")
    } else if (kc == canon_history) {
      has_history = 1
      if (m_val_type[i] != "array") die("history must be an array")
    }
  }

  if (!has_approved) die("missing approved")
  if (!has_state) die("missing state")
  if (!has_history) die("missing history")

  result = "{"
  sep = ""
  for (i = 1; i <= mcount; i++) {
    kc = m_key_canon[i]
    if (kc == canon_draft) continue

    if (kc == canon_state) {
      v = "\"active\""
    } else if (kc == canon_history) {
      raw = m_val_raw[i]
      L = length(raw)
      if (m_val_count[i] > 0) {
        v = substr(raw, 1, L - 1) ",\"active\"]"
      } else {
        v = substr(raw, 1, L - 1) "\"active\"]"
      }
    } else {
      v = m_val_raw[i]
    }

    result = result sep m_key_raw[i] ":" v
    sep = ","
  }
  result = result "}"
}

function ascii_canon(str,   i, out) {
  out = ""
  for (i = 1; i <= length(str); i++) {
    out = out sprintf("%06X", byteval[substr(str, i, 1)])
  }
  return out
}

BEGIN {
  for (i = 1; i < 256; i++) {
    ch = sprintf("%c", i)
    if (length(ch) == 1) byteval[ch] = i
  }
  canon_approved = ascii_canon("approved")
  canon_state = ascii_canon("state")
  canon_draft = ascii_canon("draft")
  canon_history = ascii_canon("history")
  canon_ready = ascii_canon("ready")
  content = ""
  have = 0
  obj_counter = 0
  p = 1
  n = 0
}

{
  if (have == 0) {
    content = $0
    have = 1
  } else {
    content = content "\n" $0
  }
}

END {
  s = content
  n = length(s)
  p = 1
  parse_root()
  printf "%s", result
}
' < "$file"
) || fail "invalid ticket.json"

[[ -n "$new" ]] || fail "invalid ticket.json"

if ! print -rn -- "$new" > "$file"; then
  fail "cannot write ticket.json"
fi

exit 0
