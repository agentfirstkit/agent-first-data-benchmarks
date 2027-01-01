die() {
  if [ "$#" -gt 0 ]; then
    printf '%s\n' "$*" >&2
  fi
  exit 1
}

if [ "$#" -lt 1 ] || [ -z "$1" ]; then
  die "missing ROOT"
fi

root=$1
if [ ! -d "$root" ]; then
  die "ROOT is not a directory"
fi

case $root in
  /*) ;;
  *) root="./$root" ;;
esac

settings="$root/settings.json"
jobs_dir="$root/jobs"
report="$root/failed.json"

AWK_PROG='
function canon_ascii(s,    i, res) {
  res = ""
  for (i = 1; i <= length(s); i++) {
    res = res sprintf("%06x", ORD[substr(s, i, 1)])
  }
  return res
}

function read_file(path,    line, r, s) {
  s = ""
  while ((r = (getline line < path)) > 0) {
    s = s line "\n"
  }
  close(path)
  if (r < 0) return 0
  J = s
  N = length(J)
  POS = 1
  return 1
}

function skip_ws(    c) {
  while (POS <= N) {
    c = substr(J, POS, 1)
    if (c == " " || c == "\t" || c == "\n" || c == "\r") {
      POS++
    } else {
      break
    }
  }
}

function hex4(    i, c, v, d) {
  if (POS + 3 > N) return -1
  v = 0
  for (i = 0; i < 4; i++) {
    c = substr(J, POS + i, 1)
    if (c >= "0" && c <= "9") {
      d = ORD[c] - 48
    } else if (c >= "a" && c <= "f") {
      d = ORD[c] - 87
    } else if (c >= "A" && c <= "F") {
      d = ORD[c] - 55
    } else {
      return -1
    }
    v = v * 16 + d
  }
  POS += 4
  return v
}

function json_escape(cp,    x, hi, lo) {
  if (cp == 34) return "\\\""
  if (cp == 92) return "\\\\"
  if (cp == 8) return "\\b"
  if (cp == 9) return "\\t"
  if (cp == 10) return "\\n"
  if (cp == 12) return "\\f"
  if (cp == 13) return "\\r"
  if (cp < 32 || cp == 127) return sprintf("\\u%04x", cp)
  if (cp >= 32 && cp <= 126) return sprintf("%c", cp)
  if (cp <= 65535) return sprintf("\\u%04x", cp)
  x = cp - 65536
  hi = 55296 + int(x / 1024)
  lo = 56320 + (x % 1024)
  return sprintf("\\u%04x\\u%04x", hi, lo)
}

function parse_string(    c, b, cp, esc, hi, lo, b1, b2, b3) {
  if (POS > N || substr(J, POS, 1) != "\"") return 0
  POS++
  str_key = ""
  str_out = ""
  while (POS <= N) {
    c = substr(J, POS, 1)
    if (c == "\"") {
      POS++
      return 1
    }
    if (c == "\\") {
      POS++
      if (POS > N) return 0
      esc = substr(J, POS, 1)
      POS++
      if (esc == "\"") {
        cp = 34
      } else if (esc == "\\") {
        cp = 92
      } else if (esc == "/") {
        cp = 47
      } else if (esc == "b") {
        cp = 8
      } else if (esc == "f") {
        cp = 12
      } else if (esc == "n") {
        cp = 10
      } else if (esc == "r") {
        cp = 13
      } else if (esc == "t") {
        cp = 9
      } else if (esc == "u") {
        hi = hex4()
        if (hi < 0) return 0
        if (hi >= 55296 && hi <= 56319) {
          if (POS + 1 > N) return 0
          if (substr(J, POS, 1) != "\\") return 0
          if (substr(J, POS + 1, 1) != "u") return 0
          POS += 2
          lo = hex4()
          if (lo < 0) return 0
          if (lo < 56320 || lo > 57343) return 0
          cp = 65536 + (hi - 55296) * 1024 + (lo - 56320)
        } else if (hi >= 56320 && hi <= 57343) {
          return 0
        } else {
          cp = hi
        }
      } else {
        return 0
      }
    } else {
      b = ORD[c]
      if (b == 0) return 0
      if (b < 32) return 0
      if (b < 128) {
        cp = b
        POS++
      } else if (b >= 194 && b <= 223) {
        if (POS + 1 > N) return 0
        b1 = ORD[substr(J, POS + 1, 1)]
        if (b1 < 128 || b1 > 191) return 0
        cp = (b - 192) * 64 + (b1 - 128)
        POS += 2
      } else if (b >= 224 && b <= 239) {
        if (POS + 2 > N) return 0
        b1 = ORD[substr(J, POS + 1, 1)]
        b2 = ORD[substr(J, POS + 2, 1)]
        if (b2 < 128 || b2 > 191) return 0
        if (b == 224) {
          if (b1 < 160 || b1 > 191) return 0
        } else if (b == 237) {
          if (b1 < 128 || b1 > 159) return 0
        } else {
          if (b1 < 128 || b1 > 191) return 0
        }
        cp = (b - 224) * 4096 + (b1 - 128) * 64 + (b2 - 128)
        POS += 3
      } else if (b >= 240 && b <= 244) {
        if (POS + 3 > N) return 0
        b1 = ORD[substr(J, POS + 1, 1)]
        b2 = ORD[substr(J, POS + 2, 1)]
        b3 = ORD[substr(J, POS + 3, 1)]
        if (b2 < 128 || b2 > 191 || b3 < 128 || b3 > 191) return 0
        if (b == 240) {
          if (b1 < 144 || b1 > 191) return 0
        } else if (b == 244) {
          if (b1 < 128 || b1 > 143) return 0
        } else {
          if (b1 < 128 || b1 > 191) return 0
        }
        cp = (b - 240) * 262144 + (b1 - 128) * 4096 + (b2 - 128) * 64 + (b3 - 128)
        POS += 4
      } else {
        return 0
      }
    }
    str_key = str_key sprintf("%06x", cp)
    str_out = str_out json_escape(cp)
  }
  return 0
}

function parse_number(    c) {
  if (POS > N) return 0
  c = substr(J, POS, 1)
  if (c == "-") {
    POS++
    if (POS > N) return 0
    c = substr(J, POS, 1)
  }
  if (c == "0") {
    POS++
    if (POS <= N) {
      c = substr(J, POS, 1)
      if (c >= "0" && c <= "9") return 0
    }
  } else if (c >= "1" && c <= "9") {
    POS++
    while (POS <= N) {
      c = substr(J, POS, 1)
      if (c >= "0" && c <= "9") POS++
      else break
    }
  } else {
    return 0
  }
  if (POS <= N) {
    c = substr(J, POS, 1)
    if (c == ".") {
      POS++
      if (POS > N) return 0
      c = substr(J, POS, 1)
      if (!(c >= "0" && c <= "9")) return 0
      while (POS <= N) {
        c = substr(J, POS, 1)
        if (c >= "0" && c <= "9") POS++
        else break
      }
    }
  }
  if (POS <= N) {
    c = substr(J, POS, 1)
    if (c == "e" || c == "E") {
      POS++
      if (POS > N) return 0
      c = substr(J, POS, 1)
      if (c == "+" || c == "-") {
        POS++
        if (POS > N) return 0
        c = substr(J, POS, 1)
      }
      if (!(c >= "0" && c <= "9")) return 0
      while (POS <= N) {
        c = substr(J, POS, 1)
        if (c >= "0" && c <= "9") POS++
        else break
      }
    }
  }
  return 1
}

function parse_literal(word, len) {
  if (POS + len - 1 > N) return 0
  if (substr(J, POS, len) != word) return 0
  POS += len
  return 1
}

function parse_value(depth,    c) {
  skip_ws()
  if (POS > N) return 0
  c = substr(J, POS, 1)
  if (c == "{") {
    if (!parse_object(depth)) return 0
    last_type = "object"
    return 1
  } else if (c == "[") {
    if (!parse_array(depth)) return 0
    last_type = "array"
    return 1
  } else if (c == "\"") {
    if (!parse_string()) return 0
    last_type = "string"
    return 1
  } else if (c == "t") {
    if (!parse_literal("true", 4)) return 0
    last_type = "boolean"
    last_bool = 1
    return 1
  } else if (c == "f") {
    if (!parse_literal("false", 5)) return 0
    last_type = "boolean"
    last_bool = 0
    return 1
  } else if (c == "n") {
    if (!parse_literal("null", 4)) return 0
    last_type = "null"
    return 1
  } else if (c == "-" || (c >= "0" && c <= "9")) {
    if (!parse_number()) return 0
    last_type = "number"
    return 1
  }
  return 0
}

function parse_object(depth,    seen, c, key) {
  delete seen
  POS++
  skip_ws()
  if (POS > N) return 0
  c = substr(J, POS, 1)
  if (c == "}") {
    POS++
    return 1
  }
  while (1) {
    skip_ws()
    if (POS > N) return 0
    if (substr(J, POS, 1) != "\"") return 0
    if (!parse_string()) return 0
    key = str_key
    if (("k" key) in seen) return 0
    seen["k" key] = 1
    skip_ws()
    if (POS > N || substr(J, POS, 1) != ":") return 0
    POS++
    if (!parse_value(depth + 1)) return 0
    skip_ws()
    if (POS > N) return 0
    c = substr(J, POS, 1)
    if (c == ",") {
      POS++
      continue
    }
    if (c == "}") {
      POS++
      return 1
    }
    return 0
  }
}

function parse_array(depth,    c) {
  POS++
  skip_ws()
  if (POS > N) return 0
  c = substr(J, POS, 1)
  if (c == "]") {
    POS++
    return 1
  }
  while (1) {
    if (!parse_value(depth + 1)) return 0
    skip_ws()
    if (POS > N) return 0
    c = substr(J, POS, 1)
    if (c == ",") {
      POS++
      continue
    }
    if (c == "]") {
      POS++
      return 1
    }
    return 0
  }
}

function parse_settings(    seen, key, found, enabled, c) {
  delete seen
  if (!read_file(ARGV[1])) return -1
  POS = 1
  skip_ws()
  if (POS > N || substr(J, POS, 1) != "{") return -1
  POS++
  found = 0
  enabled = 0
  skip_ws()
  if (POS > N) return -1
  c = substr(J, POS, 1)
  if (c == "}") {
    POS++
  } else {
    while (1) {
      skip_ws()
      if (POS > N || substr(J, POS, 1) != "\"") return -1
      if (!parse_string()) return -1
      key = str_key
      if (("k" key) in seen) return -1
      seen["k" key] = 1
      skip_ws()
      if (POS > N || substr(J, POS, 1) != ":") return -1
      POS++
      if (!parse_value(1)) return -1
      if (key == CAN_ENABLED) {
        if (last_type != "boolean") return -1
        found = 1
        enabled = last_bool
      }
      skip_ws()
      if (POS > N) return -1
      c = substr(J, POS, 1)
      if (c == ",") {
        POS++
        continue
      }
      if (c == "}") {
        POS++
        break
      }
      return -1
    }
  }
  skip_ws()
  if (POS <= N) return -1
  if (!found) return -1
  return enabled
}

function process_job(path, emit_mode,    seen, key, c, found_f, found_n, fval, nkey, nout) {
  delete seen
  if (!read_file(path)) return 0
  POS = 1
  skip_ws()
  if (POS > N || substr(J, POS, 1) != "{") return 0
  POS++
  found_f = 0
  found_n = 0
  fval = 0
  nkey = ""
  nout = ""
  skip_ws()
  if (POS > N) return 0
  c = substr(J, POS, 1)
  if (c == "}") {
    POS++
  } else {
    while (1) {
      skip_ws()
      if (POS > N || substr(J, POS, 1) != "\"") return 0
      if (!parse_string()) return 0
      key = str_key
      if (("k" key) in seen) return 0
      seen["k" key] = 1
      skip_ws()
      if (POS > N || substr(J, POS, 1) != ":") return 0
      POS++
      if (!parse_value(1)) return 0
      if (key == CAN_FAILED) {
        if (last_type != "boolean") return 0
        found_f = 1
        fval = last_bool
      } else if (key == CAN_NAME) {
        if (last_type != "string") return 0
        if (str_key == "") return 0
        found_n = 1
        nkey = str_key
        nout = str_out
      }
      skip_ws()
      if (POS > N) return 0
      c = substr(J, POS, 1)
      if (c == ",") {
        POS++
        continue
      }
      if (c == "}") {
        POS++
        break
      }
      return 0
    }
  }
  skip_ws()
  if (POS <= N) return 0
  if (!found_f || !found_n) return 0
  if (emit_mode && fval == 1) {
    printf "%s\t%s\n", nkey, nout
  }
  return 1
}

BEGIN {
  for (i = 1; i <= 255; i++) {
    ORD[sprintf("%c", i)] = i
  }
  CAN_ENABLED = canon_ascii("enabled")
  CAN_FAILED = canon_ascii("failed")
  CAN_NAME = canon_ascii("name")
  if (mode == "settings") {
    res = parse_settings()
    if (res < 0) exit 1
    if (res == 1) print "true"
    else print "false"
    exit 0
  } else if (mode == "validate" || mode == "emit") {
    emit_now = (mode == "emit")
    for (i = 1; i < ARGC; i++) {
      if (!process_job(ARGV[i], emit_now)) exit 1
    }
    exit 0
  }
  exit 1
}
'

if [ ! -f "$settings" ] || [ -L "$settings" ]; then
  die "missing or invalid settings.json"
fi

enabled=$(LC_ALL=C awk -v mode=settings "$AWK_PROG" "$settings")
st=$?
if [ "$st" -ne 0 ]; then
  die "invalid settings.json"
fi

if [ "$enabled" = "false" ]; then
  exit 0
fi
if [ "$enabled" != "true" ]; then
  die "invalid settings.json"
fi

if [ ! -d "$jobs_dir" ] || [ -L "$jobs_dir" ]; then
  die "missing or invalid jobs directory"
fi

shopt -s dotglob nullglob
job_files=()
for p in "$jobs_dir"/*.json; do
  if [ -f "$p" ] && [ ! -L "$p" ]; then
    job_files+=("$p")
  fi
done

if [ "${#job_files[@]}" -gt 0 ]; then
  LC_ALL=C awk -v mode=validate "$AWK_PROG" "${job_files[@]}"
  st=$?
  if [ "$st" -ne 0 ]; then
    die "invalid job file"
  fi
fi

tmp=""
cleanup() {
  if [ -n "$tmp" ]; then
    rm -f -- "$tmp" 2>/dev/null || true
  fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

tmp=$(mktemp "$root/.failed.json.XXXXXX")
st=$?
if [ "$st" -ne 0 ] || [ -z "$tmp" ]; then
  die "could not create temporary file"
fi

set -o pipefail
if [ "${#job_files[@]}" -gt 0 ]; then
  LC_ALL=C awk -v mode=emit "$AWK_PROG" "${job_files[@]}" |
    LC_ALL=C sort -t $'\t' -k1,1 |
    LC_ALL=C awk -F '\t' 'BEGIN { printf "[" } { if (NR > 1) printf ","; printf "\"%s\"", $2 } END { printf "]\n" }' > "$tmp"
  st=$?
else
  LC_ALL=C awk 'BEGIN { printf "[]\n" }' > "$tmp"
  st=$?
fi
if [ "$st" -ne 0 ]; then
  die "could not generate report"
fi

mv -f "$tmp" "$report"
st=$?
if [ "$st" -ne 0 ]; then
  die "could not replace failed.json"
fi
tmp=""
exit 0
