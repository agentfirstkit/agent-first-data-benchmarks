export LC_ALL=C
set -o pipefail

if [ "$#" -lt 1 ]; then
  exit 1
fi
root=$1
if [ ! -d "$root" ]; then
  exit 1
fi

AWKPROG=$(cat <<'AWK'
function fail() {
  BAD = 1
  return 0
}

function ordb(c) {
  return index(BYTETABLE, c) - 1
}

function isdigit(c) {
  return (c != "" && index("0123456789", c) > 0)
}

function is_ws(c) {
  return (c == " " || c == "\t" || c == "\n" || c == "\r")
}

function skip_ws() {
  while (P <= L) {
    c = substr(S, P, 1)
    if (!is_ws(c)) break
    P++
  }
}

function hexval(c,   idx) {
  idx = index("0123456789abcdefABCDEF", c)
  if (idx == 0) return -1
  if (idx <= 16) return idx - 1
  return idx - 7
}

function utf8(cp,   b1, b2, b3, b4) {
  if (cp < 0) return ""
  if (cp < 128) {
    return sprintf("%c", cp)
  }
  if (cp < 2048) {
    b1 = 192 + int(cp / 64)
    b2 = 128 + (cp % 64)
    return sprintf("%c%c", b1, b2)
  }
  if (cp < 65536) {
    b1 = 224 + int(cp / 4096)
    b2 = 128 + (int(cp / 64) % 64)
    b3 = 128 + (cp % 64)
    return sprintf("%c%c%c", b1, b2, b3)
  }
  b1 = 240 + int(cp / 262144)
  b2 = 128 + (int(cp / 4096) % 64)
  b3 = 128 + (int(cp / 64) % 64)
  b4 = 128 + (cp % 64)
  return sprintf("%c%c%c%c", b1, b2, b3, b4)
}

function parse_string(   c, e, v, lo, cp, k, hv) {
  if (BAD) return 0
  if (substr(S, P, 1) != "\"") return fail()
  P++
  DEC = ""
  while (P <= L) {
    c = substr(S, P, 1)
    if (c == "\"") {
      P++
      return 1
    }
    if (c == "\\") {
      P++
      if (P > L) return fail()
      e = substr(S, P, 1)
      P++
      if (e == "\"") DEC = DEC "\""
      else if (e == "\\") DEC = DEC "\\"
      else if (e == "/") DEC = DEC "/"
      else if (e == "b") DEC = DEC sprintf("%c", 8)
      else if (e == "f") DEC = DEC sprintf("%c", 12)
      else if (e == "n") DEC = DEC sprintf("%c", 10)
      else if (e == "r") DEC = DEC sprintf("%c", 13)
      else if (e == "t") DEC = DEC sprintf("%c", 9)
      else if (e == "u") {
        if (P + 3 > L) return fail()
        v = 0
        for (k = 0; k < 4; k++) {
          hv = hexval(substr(S, P, 1))
          if (hv < 0) return fail()
          v = v * 16 + hv
          P++
        }
        if (v >= 55296 && v <= 56319) {
          if (substr(S, P, 2) != "\\u") return fail()
          P += 2
          if (P + 3 > L) return fail()
          lo = 0
          for (k = 0; k < 4; k++) {
            hv = hexval(substr(S, P, 1))
            if (hv < 0) return fail()
            lo = lo * 16 + hv
            P++
          }
          if (lo < 56320 || lo > 57343) return fail()
          cp = 65536 + (v - 55296) * 1024 + (lo - 56320)
          DEC = DEC utf8(cp)
        } else if (v >= 56320 && v <= 57343) {
          return fail()
        } else {
          DEC = DEC utf8(v)
        }
      } else {
        return fail()
      }
    } else {
      if (ordb(c) < 32) return fail()
      DEC = DEC c
      P++
    }
  }
  return fail()
}

function parse_number(   c) {
  if (substr(S, P, 1) == "-") P++
  c = substr(S, P, 1)
  if (c == "0") {
    P++
    if (isdigit(substr(S, P, 1))) return fail()
  } else if (c >= "1" && c <= "9") {
    P++
    while (isdigit(substr(S, P, 1))) P++
  } else {
    return fail()
  }
  if (substr(S, P, 1) == ".") {
    P++
    if (!isdigit(substr(S, P, 1))) return fail()
    while (isdigit(substr(S, P, 1))) P++
  }
  c = substr(S, P, 1)
  if (c == "e" || c == "E") {
    P++
    c = substr(S, P, 1)
    if (c == "+" || c == "-") {
      P++
      c = substr(S, P, 1)
    }
    if (!isdigit(c)) return fail()
    while (isdigit(substr(S, P, 1))) P++
  }
  return 1
}

function parse_literal(w,   n) {
  n = length(w)
  if (substr(S, P, n) != w) return fail()
  P += n
  return 1
}

function parse_array(depth,   c) {
  if (BAD) return 0
  if (depth > 512) return fail()
  P++
  skip_ws()
  if (substr(S, P, 1) == "]") {
    P++
    return 1
  }
  while (!BAD) {
    if (!parse_value(depth + 1)) return 0
    skip_ws()
    c = substr(S, P, 1)
    if (c == ",") {
      P++
      skip_ws()
      continue
    }
    if (c == "]") {
      P++
      return 1
    }
    return fail()
  }
  return 0
}

function parse_object(depth,   c) {
  if (BAD) return 0
  if (depth > 512) return fail()
  P++
  skip_ws()
  if (substr(S, P, 1) == "}") {
    P++
    return 1
  }
  while (!BAD) {
    skip_ws()
    if (substr(S, P, 1) != "\"") return fail()
    if (!parse_string()) return 0
    skip_ws()
    if (substr(S, P, 1) != ":") return fail()
    P++
    skip_ws()
    if (!parse_value(depth + 1)) return 0
    skip_ws()
    c = substr(S, P, 1)
    if (c == ",") {
      P++
      continue
    }
    if (c == "}") {
      P++
      return 1
    }
    return fail()
  }
  return 0
}

function parse_value(depth,   c) {
  if (BAD) return 0
  if (depth > 512) return fail()
  c = substr(S, P, 1)
  if (c == "\"") return parse_string()
  if (c == "{") return parse_object(depth + 1)
  if (c == "[") return parse_array(depth + 1)
  if (c == "t") return parse_literal("true")
  if (c == "f") return parse_literal("false")
  if (c == "n") return parse_literal("null")
  if (c == "-" || isdigit(c)) return parse_number()
  return fail()
}

function parse_typed_bool(depth,   c) {
  c = substr(S, P, 1)
  if (c == "t") {
    if (!parse_literal("true")) return 0
    VTYPE = "bool"
    VBOOL = 1
    return 1
  }
  if (c == "f") {
    if (!parse_literal("false")) return 0
    VTYPE = "bool"
    VBOOL = 0
    return 1
  }
  VTYPE = "other"
  return parse_value(depth + 1)
}

function parse_typed_string(depth) {
  if (substr(S, P, 1) == "\"") {
    if (!parse_string()) return 0
    VTYPE = "string"
    return 1
  }
  VTYPE = "other"
  return parse_value(depth + 1)
}

function parse_top(depth,   c, key) {
  if (substr(S, P, 1) != "{") return fail()
  P++
  skip_ws()
  if (substr(S, P, 1) == "}") {
    P++
    return 1
  }
  while (!BAD) {
    skip_ws()
    if (substr(S, P, 1) != "\"") return fail()
    if (!parse_string()) return 0
    key = DEC
    skip_ws()
    if (substr(S, P, 1) != ":") return fail()
    P++
    skip_ws()
    if (mode == "policy" && key == "enabled") {
      if (!parse_typed_bool(depth)) return 0
      F_enabled_found++
      if (VTYPE == "bool") F_enabled_val = VBOOL
      else F_enabled_bad = 1
    } else if (mode == "health" && key == "healthy") {
      if (!parse_typed_bool(depth)) return 0
      F_healthy_found++
      if (VTYPE == "bool") F_healthy_val = VBOOL
      else F_healthy_bad = 1
    } else if (mode == "route" && key == "live") {
      if (!parse_typed_bool(depth)) return 0
      F_live_found++
      if (VTYPE == "bool") F_live_val = VBOOL
      else F_live_bad = 1
    } else if (mode == "route" && key == "name") {
      if (!parse_typed_string(depth)) return 0
      F_name_found++
      if (VTYPE == "string") F_name_val = DEC
      else F_name_bad = 1
    } else {
      if (!parse_value(depth + 1)) return 0
    }
    skip_ws()
    c = substr(S, P, 1)
    if (c == ",") {
      P++
      continue
    }
    if (c == "}") {
      P++
      return 1
    }
    return fail()
  }
  return 0
}

function to_hex(s,   i, n, c, v, out) {
  out = ""
  n = length(s)
  for (i = 1; i <= n; i++) {
    c = substr(s, i, 1)
    v = ordb(c)
    out = out substr(HEXOUT, int(v / 16) + 1, 1) substr(HEXOUT, (v % 16) + 1, 1)
  }
  return out
}

BEGIN {
  BYTETABLE = ""
  for (bi = 0; bi < 256; bi++) {
    BYTETABLE = BYTETABLE sprintf("%c", bi)
  }
  HEXOUT = "0123456789ABCDEF"
  BAD = 0
  P = 1
  S = ""
  L = 0
  VTYPE = ""
  VBOOL = 0
  DEC = ""
  F_enabled_found = 0
  F_enabled_val = 0
  F_enabled_bad = 0
  F_healthy_found = 0
  F_healthy_val = 0
  F_healthy_bad = 0
  F_live_found = 0
  F_live_val = 0
  F_live_bad = 0
  F_name_found = 0
  F_name_val = ""
  F_name_bad = 0

  file = ENVIRON["JSON_FILE"]
  S = ""
  r = 0
  while ((r = (getline line < file)) > 0) {
    S = S line "\n"
  }
  if (r < 0) exit 1
  close(file)
  L = length(S)
  P = 1

  skip_ws()
  if (substr(S, P, 1) != "{") exit 1
  if (!parse_top(0)) exit 1
  skip_ws()
  if (P <= L) exit 1

  if (mode == "policy") {
    if (!F_enabled_found || F_enabled_bad) exit 1
    if (F_enabled_val) print "true"
    else print "false"
    exit 0
  }
  if (mode == "health") {
    if (!F_healthy_found || F_healthy_bad) exit 1
    if (F_healthy_val) print "true"
    else print "false"
    exit 0
  }
  if (mode == "route") {
    if (!F_live_found || F_live_bad) exit 1
    if (!F_name_found || F_name_bad) exit 1
    if (length(F_name_val) == 0) exit 1
    if (F_live_val) print to_hex(F_name_val)
    exit 0
  }
  exit 1
}
AWK
) || exit 1

ENCODEPROG=$(cat <<'AWK'
function ordb(c) {
  return index(BYTETABLE, c) - 1
}
function hexval(c,   idx) {
  idx = index("0123456789ABCDEF", c)
  if (idx == 0) return -1
  return idx - 1
}
BEGIN {
  BYTETABLE = ""
  for (bi = 0; bi < 256; bi++) {
    BYTETABLE = BYTETABLE sprintf("%c", bi)
  }
  count = 0
  bad = 0
  printf "["
}
{
  line = $0
  if (line == "") next
  n = length(line)
  if ((n % 2) != 0) {
    bad = 1
    exit 1
  }
  name = ""
  for (i = 1; i <= n; i += 2) {
    hi = hexval(substr(line, i, 1))
    lo = hexval(substr(line, i + 1, 1))
    if (hi < 0 || lo < 0) {
      bad = 1
      exit 1
    }
    name = name sprintf("%c", hi * 16 + lo)
  }
  out = ""
  m = length(name)
  for (i = 1; i <= m; i++) {
    c = substr(name, i, 1)
    v = ordb(c)
    if (v == 34) out = out "\\\""
    else if (v == 92) out = out "\\\\"
    else if (v == 8) out = out "\\b"
    else if (v == 9) out = out "\\t"
    else if (v == 10) out = out "\\n"
    else if (v == 12) out = out "\\f"
    else if (v == 13) out = out "\\r"
    else if (v < 32) out = out sprintf("\\u%04x", v)
    else out = out c
  }
  if (count > 0) printf ","
  printf "\"%s\"", out
  count++
}
END {
  if (bad) exit 1
  printf "]\n"
}
AWK
) || exit 1

if [ ! -f "$root/policy.json" ]; then
  exit 1
fi
if ! policy_out=$(JSON_FILE="$root/policy.json" awk -v mode=policy "$AWKPROG" </dev/null); then
  exit 1
fi
if [ "$policy_out" = "false" ]; then
  exit 0
fi
if [ "$policy_out" != "true" ]; then
  exit 1
fi

if [ ! -f "$root/primary.json" ]; then
  exit 1
fi
if ! primary_health=$(JSON_FILE="$root/primary.json" awk -v mode=health "$AWKPROG" </dev/null); then
  exit 1
fi
if [ "$primary_health" = "true" ]; then
  selected="$root/primary"
elif [ "$primary_health" = "false" ]; then
  if [ ! -f "$root/backup.json" ]; then
    exit 1
  fi
  if ! backup_health=$(JSON_FILE="$root/backup.json" awk -v mode=health "$AWKPROG" </dev/null); then
    exit 1
  fi
  if [ "$backup_health" = "true" ]; then
    selected="$root/backup"
  else
    exit 1
  fi
else
  exit 1
fi

if [ ! -d "$selected" ]; then
  exit 1
fi

shopt -s dotglob nullglob
collected=""
for f in "$selected"/*.json; do
  if [ -f "$f" ]; then
    if ! route_out=$(JSON_FILE="$f" awk -v mode=route "$AWKPROG" </dev/null); then
      exit 1
    fi
    if [ -n "$route_out" ]; then
      if [ -n "$collected" ]; then
        collected="$collected"$'\n'"$route_out"
      else
        collected="$route_out"
      fi
    fi
  fi
done

out_path="$root/routes.json"
if [ -L "$out_path" ] || { [ -e "$out_path" ] && [ ! -f "$out_path" ]; }; then
  exit 1
fi

if ! tmp=$(mktemp -- "$root/.routes.json.XXXXXX"); then
  exit 1
fi
trap 'if [ -n "$tmp" ]; then rm -f -- "$tmp"; fi' EXIT

if [ -n "$collected" ]; then
  if ! printf '%s\n' "$collected" | LC_ALL=C sort -u | LC_ALL=C awk "$ENCODEPROG" > "$tmp"; then
    exit 1
  fi
else
  if ! printf '[]\n' > "$tmp"; then
    exit 1
  fi
fi
if ! chmod 0644 -- "$tmp"; then
  exit 1
fi
if ! mv -f -- "$tmp" "$out_path"; then
  exit 1
fi
tmp=""
exit 0
