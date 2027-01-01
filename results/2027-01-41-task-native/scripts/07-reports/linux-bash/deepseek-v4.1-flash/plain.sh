set -o pipefail

if [ "$#" -lt 1 ]; then
  exit 1
fi

ROOT=$1
IN="$ROOT/in"

if [ ! -d "$ROOT" ] || [ ! -d "$IN" ] || [ ! -r "$IN" ] || [ ! -x "$IN" ]; then
  exit 1
fi

shopt -s nullglob dotglob
files=()
for f in "$IN"/*.json; do
  if [ -f "$f" ] && [ ! -L "$f" ]; then
    files+=("$f")
  fi
done

AWK_PROGRAM='
function die() {
  ERR = 1
  exit 1
}

function init(  i, b, hi, lo, digits) {
  for (i = 0; i < 256; i++) {
    b = sprintf("%c", i)
    ORD[b] = i
  }
  ORD[""] = -1
  digits = "0123456789abcdef"
  for (i = 0; i < 256; i++) {
    hi = int(i / 16)
    lo = i % 16
    HX[i] = substr(digits, hi + 1, 1) substr(digits, lo + 1, 1)
  }
  for (i = 0; i < 10; i++) HV[48 + i] = i
  for (i = 0; i < 6; i++) {
    HV[65 + i] = 10 + i
    HV[97 + i] = 10 + i
  }
  ERR = 0
  TOP_HAS_ID = 0
  TOP_HAS_OK = 0
  TOP_OK = 0
  TOP_ID_HEX = ""
  TOP_ID_LIT = ""
}

function byteat(pos) {
  return ORD[substr(S, pos, 1)]
}

function skip_ws(  b) {
  while (P <= N) {
    b = byteat(P)
    if (b == 32 || b == 9 || b == 10 || b == 13) {
      P++
    } else {
      break
    }
  }
}

function append_byte(b) {
  STR_HEX = STR_HEX HX[b]
}

function append_cp(cp) {
  if (cp <= 127) {
    append_byte(cp)
  } else if (cp <= 2047) {
    append_byte(192 + int(cp / 64))
    append_byte(128 + (cp % 64))
  } else if (cp <= 65535) {
    append_byte(224 + int(cp / 4096))
    append_byte(128 + (int(cp / 64) % 64))
    append_byte(128 + (cp % 64))
  } else {
    append_byte(240 + int(cp / 262144))
    append_byte(128 + (int(cp / 4096) % 64))
    append_byte(128 + (int(cp / 64) % 64))
    append_byte(128 + (cp % 64))
  }
}

function read_hex4(  i, b, v) {
  if (P + 3 > N) die()
  v = 0
  for (i = 0; i < 4; i++) {
    b = byteat(P + i)
    if (!(b in HV)) die()
    v = v * 16 + HV[b]
  }
  P += 4
  return v
}

function parse_string(  start, b, b1, b2, b3, len, j, e, n, lo, cp) {
  start = P
  P++
  STR_HEX = ""
  while (P <= N) {
    b = byteat(P)
    if (b == 34) {
      P++
      VAL_TYPE = "string"
      VAL_HEX = STR_HEX
      VAL_LIT = substr(S, start, P - start)
      return
    }
    if (b == 92) {
      P++
      if (P > N) die()
      e = byteat(P)
      P++
      if (e == 34) {
        append_byte(34)
      } else if (e == 92) {
        append_byte(92)
      } else if (e == 47) {
        append_byte(47)
      } else if (e == 98) {
        append_byte(8)
      } else if (e == 102) {
        append_byte(12)
      } else if (e == 110) {
        append_byte(10)
      } else if (e == 114) {
        append_byte(13)
      } else if (e == 116) {
        append_byte(9)
      } else if (e == 117) {
        n = read_hex4()
        if (n >= 55296 && n <= 56319) {
          if (P + 5 > N) die()
          if (byteat(P) != 92 || byteat(P + 1) != 117) die()
          P += 2
          lo = read_hex4()
          if (lo < 56320 || lo > 57343) die()
          cp = 65536 + (n - 55296) * 1024 + (lo - 56320)
          append_cp(cp)
        } else if (n >= 56320 && n <= 57343) {
          die()
        } else {
          append_cp(n)
        }
      } else {
        die()
      }
      continue
    }
    if (b < 32) die()
    if (b < 128) {
      append_byte(b)
      P++
      continue
    }
    if (b >= 194 && b <= 223) {
      if (P + 1 > N) die()
      b1 = byteat(P + 1)
      if (b1 < 128 || b1 > 191) die()
      len = 2
    } else if (b == 224) {
      if (P + 2 > N) die()
      b1 = byteat(P + 1)
      b2 = byteat(P + 2)
      if (b1 < 160 || b1 > 191 || b2 < 128 || b2 > 191) die()
      len = 3
    } else if ((b >= 225 && b <= 236) || b == 238 || b == 239) {
      if (P + 2 > N) die()
      b1 = byteat(P + 1)
      b2 = byteat(P + 2)
      if (b1 < 128 || b1 > 191 || b2 < 128 || b2 > 191) die()
      len = 3
    } else if (b == 237) {
      if (P + 2 > N) die()
      b1 = byteat(P + 1)
      b2 = byteat(P + 2)
      if (b1 < 128 || b1 > 159 || b2 < 128 || b2 > 191) die()
      len = 3
    } else if (b == 240) {
      if (P + 3 > N) die()
      b1 = byteat(P + 1)
      b2 = byteat(P + 2)
      b3 = byteat(P + 3)
      if (b1 < 144 || b1 > 191 || b2 < 128 || b2 > 191 || b3 < 128 || b3 > 191) die()
      len = 4
    } else if (b >= 241 && b <= 243) {
      if (P + 3 > N) die()
      b1 = byteat(P + 1)
      b2 = byteat(P + 2)
      b3 = byteat(P + 3)
      if (b1 < 128 || b1 > 191 || b2 < 128 || b2 > 191 || b3 < 128 || b3 > 191) die()
      len = 4
    } else if (b == 244) {
      if (P + 3 > N) die()
      b1 = byteat(P + 1)
      b2 = byteat(P + 2)
      b3 = byteat(P + 3)
      if (b1 < 128 || b1 > 143 || b2 < 128 || b2 > 191 || b3 < 128 || b3 > 191) die()
      len = 4
    } else {
      die()
    }
    for (j = 0; j < len; j++) append_byte(byteat(P + j))
    P += len
  }
  die()
}

function parse_number(  b, d) {
  if (byteat(P) == 45) P++
  if (P > N) die()
  b = byteat(P)
  if (b < 48 || b > 57) die()
  if (b == 48) {
    P++
    if (P <= N) {
      d = byteat(P)
      if (d >= 48 && d <= 57) die()
    }
  } else {
    P++
    while (P <= N) {
      d = byteat(P)
      if (d >= 48 && d <= 57) P++
      else break
    }
  }
  if (P <= N && byteat(P) == 46) {
    P++
    if (P > N) die()
    d = byteat(P)
    if (d < 48 || d > 57) die()
    while (P <= N) {
      d = byteat(P)
      if (d >= 48 && d <= 57) P++
      else break
    }
  }
  if (P <= N) {
    b = byteat(P)
    if (b == 101 || b == 69) {
      P++
      if (P <= N) {
        b = byteat(P)
        if (b == 43 || b == 45) P++
      }
      if (P > N) die()
      d = byteat(P)
      if (d < 48 || d > 57) die()
      while (P <= N) {
        d = byteat(P)
        if (d >= 48 && d <= 57) P++
        else break
      }
    }
  }
  VAL_TYPE = "number"
}

function expect_lit(lit,  L) {
  L = length(lit)
  if (P + L - 1 > N) die()
  if (substr(S, P, L) != lit) die()
  P += L
  if (lit == "true") {
    VAL_TYPE = "boolean"
    VAL_BOOL = 1
  } else if (lit == "false") {
    VAL_TYPE = "boolean"
    VAL_BOOL = 0
  } else {
    VAL_TYPE = "null"
  }
}

function parse_value(depth,  b) {
  if (depth > 8192) die()
  skip_ws()
  if (P > N) die()
  b = byteat(P)
  if (b == 123) {
    parse_object(depth)
  } else if (b == 91) {
    parse_array(depth)
  } else if (b == 34) {
    parse_string()
  } else if (b == 116) {
    expect_lit("true")
  } else if (b == 102) {
    expect_lit("false")
  } else if (b == 110) {
    expect_lit("null")
  } else if (b == 45 || (b >= 48 && b <= 57)) {
    parse_number()
  } else {
    die()
  }
}

function parse_array(depth,  c) {
  if (depth > 8192) die()
  P++
  skip_ws()
  if (P > N) die()
  if (byteat(P) == 93) {
    P++
    VAL_TYPE = "array"
    return
  }
  while (1) {
    parse_value(depth + 1)
    skip_ws()
    if (P > N) die()
    c = byteat(P)
    if (c == 44) {
      P++
    } else if (c == 93) {
      P++
      break
    } else {
      die()
    }
  }
  VAL_TYPE = "array"
}

function parse_object(depth,  keys, khex, kkey, c) {
  if (depth > 8192) die()
  P++
  skip_ws()
  if (P > N) die()
  if (byteat(P) == 125) {
    P++
    VAL_TYPE = "object"
    return
  }
  while (1) {
    skip_ws()
    if (P > N || byteat(P) != 34) die()
    parse_string()
    khex = VAL_HEX
    kkey = "K" khex
    if (kkey in keys) die()
    keys[kkey] = 1
    skip_ws()
    if (P > N || byteat(P) != 58) die()
    P++
    parse_value(depth + 1)
    if (depth == 1) {
      if (khex == "6964") {
        if (TOP_HAS_ID) die()
        if (VAL_TYPE != "string" || VAL_HEX == "") die()
        TOP_HAS_ID = 1
        TOP_ID_HEX = VAL_HEX
        TOP_ID_LIT = VAL_LIT
      } else if (khex == "6f6b") {
        if (TOP_HAS_OK) die()
        if (VAL_TYPE != "boolean") die()
        TOP_HAS_OK = 1
        TOP_OK = VAL_BOOL
      }
    }
    skip_ws()
    if (P > N) die()
    c = byteat(P)
    if (c == 44) {
      P++
    } else if (c == 125) {
      P++
      break
    } else {
      die()
    }
  }
  VAL_TYPE = "object"
}

function parse_top() {
  skip_ws()
  if (P > N) die()
  if (byteat(P) != 123) die()
  parse_object(1)
  skip_ws()
  if (P <= N) die()
  if (!TOP_HAS_ID || !TOP_HAS_OK) die()
}

BEGIN {
  init()
  S = ""
  P = 1
  while (1) {
    r = getline line
    if (r > 0) {
      S = S line "\n"
      continue
    }
    if (r < 0) die()
    break
  }
  N = length(S)
  parse_top()
  if (TOP_OK == 1) {
    printf "%s\t%s\n", TOP_ID_HEX, TOP_ID_LIT
  }
}
'

records=""
for f in "${files[@]}"; do
  if [ ! -r "$f" ]; then
    exit 1
  fi
  out=$(LC_ALL=C awk "$AWK_PROGRAM" < "$f")
  st=$?
  if [ "$st" -ne 0 ]; then
    exit 1
  fi
  if [ -n "$out" ]; then
    records="${records}${out}"$'\n'
  fi
done

assembled=$(printf '%s' "$records" | LC_ALL=C sort | LC_ALL=C awk -F '\t' '
BEGIN { printf "[" }
{
  if (NR > 1) printf ","
  p = index($0, "\t")
  printf "%s", substr($0, p + 1)
}
END { printf "]\n" }
')
st=$?
if [ "$st" -ne 0 ]; then
  exit 1
fi

tmp=""
cleanup() {
  if [ -n "$tmp" ]; then
    rm -f -- "$tmp" 2>/dev/null
  fi
}
trap cleanup EXIT HUP INT TERM

tmp=$(mktemp "$ROOT/.result.json.XXXXXX")
st=$?
if [ "$st" -ne 0 ]; then
  exit 1
fi

printf '%s\n' "$assembled" > "$tmp"
st=$?
if [ "$st" -ne 0 ]; then
  exit 1
fi

chmod 0644 "$tmp"
st=$?
if [ "$st" -ne 0 ]; then
  exit 1
fi

mv -f -- "$tmp" "$ROOT/result.json"
st=$?
if [ "$st" -ne 0 ]; then
  exit 1
fi
tmp=""
trap - EXIT HUP INT TERM
exit 0
