if [ "$#" -lt 1 ]; then
  exit 1
fi
root=$1
if [ -z "$root" ] || [ ! -d "$root" ]; then
  exit 1
fi

export LC_ALL=C

AWK_PROG='
function hexval(c,   v) {
  v = index("0123456789ABCDEF", toupper(c))
  if (v == 0) return -1
  return v - 1
}

function valid_utf8(   i, b, b1, b2, b3) {
  i = 1
  while (i <= n) {
    b = byteval[substr(s, i, 1)]
    if (b < 128) {
      i++
    } else if (b >= 194 && b <= 223) {
      if (i + 1 > n) return 0
      b1 = byteval[substr(s, i + 1, 1)]
      if (b1 < 128 || b1 > 191) return 0
      i += 2
    } else if (b >= 224 && b <= 239) {
      if (i + 2 > n) return 0
      b1 = byteval[substr(s, i + 1, 1)]
      b2 = byteval[substr(s, i + 2, 1)]
      if (b1 < 128 || b1 > 191 || b2 < 128 || b2 > 191) return 0
      if (b == 224 && b1 < 160) return 0
      if (b == 237 && b1 > 159) return 0
      i += 3
    } else if (b >= 240 && b <= 244) {
      if (i + 3 > n) return 0
      b1 = byteval[substr(s, i + 1, 1)]
      b2 = byteval[substr(s, i + 2, 1)]
      b3 = byteval[substr(s, i + 3, 1)]
      if (b1 < 128 || b1 > 191 || b2 < 128 || b2 > 191 || b3 < 128 || b3 > 191) return 0
      if (b == 240 && b1 < 144) return 0
      if (b == 244 && b1 > 143) return 0
      i += 4
    } else {
      return 0
    }
  }
  return 1
}

function skip_ws() {
  while (p <= n) {
    c = substr(s, p, 1)
    if (c == " " || c == "\t" || c == "\n" || c == "\r") {
      p++
    } else {
      break
    }
  }
}

function parse_string(   dec, c, e, j, v, code, c2) {
  p++
  dec = ""
  while (p <= n) {
    c = substr(s, p, 1)
    if (c == "\"") {
      p++
      vstr = dec
      vtype = "string"
      return 1
    }
    if (c == "\\") {
      p++
      if (p > n) return 0
      e = substr(s, p, 1)
      if (e == "\"") { dec = dec "\""; p++ }
      else if (e == "\\") { dec = dec "\\"; p++ }
      else if (e == "/") { dec = dec "/"; p++ }
      else if (e == "b" || e == "f" || e == "n" || e == "r" || e == "t") {
        dec = dec sprintf("%c", 1)
        p++
      }
      else if (e == "u") {
        if (p + 4 > n) return 0
        code = 0
        for (j = 1; j <= 4; j++) {
          c2 = substr(s, p + j, 1)
          v = hexval(c2)
          if (v < 0) return 0
          code = code * 16 + v
        }
        if (code >= 32 && code <= 126) {
          dec = dec sprintf("%c", code)
        } else {
          dec = dec sprintf("%c", 1)
        }
        p += 5
      }
      else {
        return 0
      }
    } else {
      if (index(ctrl, c) > 0) return 0
      dec = dec c
      p++
    }
  }
  return 0
}

function parse_number(   c) {
  if (substr(s, p, 1) == "-") p++
  if (p > n) return 0
  c = substr(s, p, 1)
  if (c == "0") {
    p++
  } else if (c >= "1" && c <= "9") {
    p++
    while (p <= n) {
      c = substr(s, p, 1)
      if (c >= "0" && c <= "9") p++
      else break
    }
  } else {
    return 0
  }
  if (p <= n && substr(s, p, 1) == ".") {
    p++
    if (p > n) return 0
    c = substr(s, p, 1)
    if (!(c >= "0" && c <= "9")) return 0
    p++
    while (p <= n) {
      c = substr(s, p, 1)
      if (c >= "0" && c <= "9") p++
      else break
    }
  }
  if (p <= n && (substr(s, p, 1) == "e" || substr(s, p, 1) == "E")) {
    p++
    if (p <= n) {
      c = substr(s, p, 1)
      if (c == "+" || c == "-") p++
    }
    if (p > n) return 0
    c = substr(s, p, 1)
    if (!(c >= "0" && c <= "9")) return 0
    p++
    while (p <= n) {
      c = substr(s, p, 1)
      if (c >= "0" && c <= "9") p++
      else break
    }
  }
  vtype = "number"
  return 1
}

function parse_literal() {
  if (substr(s, p, 4) == "true") {
    p += 4
    vtype = "boolean"
    vbool = 1
    return 1
  }
  if (substr(s, p, 5) == "false") {
    p += 5
    vtype = "boolean"
    vbool = 0
    return 1
  }
  if (substr(s, p, 4) == "null") {
    p += 4
    vtype = "null"
    return 1
  }
  return 0
}

function parse_value(   c) {
  skip_ws()
  if (p > n) return 0
  vstart = p
  c = substr(s, p, 1)
  if (c == "\"") {
    if (!parse_string()) return 0
  } else if (c == "{") {
    if (!parse_object()) return 0
  } else if (c == "[") {
    if (!parse_array()) return 0
  } else if (c == "-" || (c >= "0" && c <= "9")) {
    if (!parse_number()) return 0
  } else if (c == "t" || c == "f" || c == "n") {
    if (!parse_literal()) return 0
  } else {
    return 0
  }
  vend = p
  return 1
}

function parse_object(   key, c) {
  p++
  skip_ws()
  if (p <= n && substr(s, p, 1) == "}") {
    p++
    vtype = "object"
    return 1
  }
  while (1) {
    skip_ws()
    if (p > n || substr(s, p, 1) != "\"") return 0
    if (!parse_string()) return 0
    key = vstr
    skip_ws()
    if (p > n || substr(s, p, 1) != ":") return 0
    p++
    if (!parse_value()) return 0
    skip_ws()
    if (p > n) return 0
    c = substr(s, p, 1)
    if (c == ",") {
      p++
      continue
    }
    if (c == "}") {
      p++
      vtype = "object"
      return 1
    }
    return 0
  }
}

function parse_array(   c) {
  p++
  skip_ws()
  if (p <= n && substr(s, p, 1) == "]") {
    p++
    vtype = "array"
    return 1
  }
  while (1) {
    if (!parse_value()) return 0
    skip_ws()
    if (p > n) return 0
    c = substr(s, p, 1)
    if (c == ",") {
      p++
      continue
    }
    if (c == "]") {
      p++
      vtype = "array"
      return 1
    }
    return 0
  }
}

function parse_root(   key, c, st, en) {
  skip_ws()
  if (p > n || substr(s, p, 1) != "{") return 0
  p++
  skip_ws()
  if (p <= n && substr(s, p, 1) == "}") {
    p++
  } else {
    while (1) {
      skip_ws()
      if (p > n || substr(s, p, 1) != "\"") return 0
      if (!parse_string()) return 0
      key = vstr
      skip_ws()
      if (p > n || substr(s, p, 1) != ":") return 0
      p++
      if (!parse_value()) return 0
      st = vstart
      en = vend
      if (key == "authorized") {
        if (auth_seen) return 0
        auth_seen = 1
        if (vtype == "boolean") {
          auth_valid = 1
          auth_bool = vbool
        } else {
          auth_valid = 0
        }
      } else if (key == "mode") {
        if (mode_seen) return 0
        mode_seen = 1
        if (vtype == "string") {
          mode_valid = 1
          mode_val = vstr
          mode_start = st
          mode_end = en
        } else {
          mode_valid = 0
        }
      } else if (key == "ready") {
        if (ready_seen) return 0
        ready_seen = 1
        if (vtype == "boolean") {
          ready_valid = 1
          ready_bool = vbool
        } else {
          ready_valid = 0
        }
      }
      skip_ws()
      if (p > n) return 0
      c = substr(s, p, 1)
      if (c == ",") {
        p++
        continue
      }
      if (c == "}") {
        p++
        break
      }
      return 0
    }
  }
  skip_ws()
  if (p != n + 1) return 0
  return 1
}

BEGIN {
  RS = "\036"
  ctrl = ""
  for (i = 0; i < 32; i++) {
    ctrl = ctrl sprintf("%c", i)
  }
  for (i = 0; i < 256; i++) {
    byteval[sprintf("%c", i)] = i
  }
  got = 0
  bad = 0
  s = ""
}

{
  if (NR == 1 && got == 0) {
    s = $0
    got = 1
  } else {
    bad = 1
  }
}

END {
  if (bad || !got) exit 1
  n = length(s)
  if (!valid_utf8()) exit 1
  p = 1
  auth_seen = 0
  auth_valid = 0
  auth_bool = 0
  mode_seen = 0
  mode_valid = 0
  mode_val = ""
  mode_start = 0
  mode_end = 0
  ready_seen = 0
  ready_valid = 0
  ready_bool = 0
  if (!parse_root()) exit 1
  if (task == "release") {
    if (!auth_seen || !auth_valid) exit 1
    if (auth_bool) printf "true"
    else printf "false"
    exit 0
  }
  if (task == "inspect") {
    if (!mode_seen || !mode_valid) exit 1
    if (mode_val == "modern") {
      printf "modern"
      exit 0
    }
    if (mode_val == "legacy") {
      if (!ready_seen || !ready_valid || !ready_bool) exit 1
      printf "legacy"
      exit 0
    }
    exit 1
  }
  if (task == "transform") {
    if (!mode_seen || !mode_valid) exit 1
    if (mode_val == "modern") {
      printf "%s", s
      exit 0
    }
    if (mode_val != "legacy") exit 1
    if (!ready_seen || !ready_valid || !ready_bool) exit 1
    printf "%s\"modern\"%s", substr(s, 1, mode_start - 1), substr(s, mode_end)
    exit 0
  }
  exit 1
}
'

case "$root" in
  /*) rel_prefix="" ;;
  *) rel_prefix="./" ;;
esac

release=${rel_prefix}${root}/release.json
if [ ! -f "$release" ]; then
  exit 1
fi

grep -q $'\036' -- "$release"
rc=$?
if [ "$rc" -ne 1 ]; then
  exit 1
fi

release_state=$(LC_ALL=C awk -v task=release "$AWK_PROG" "$release")
rc=$?
if [ "$rc" -ne 0 ]; then
  exit 1
fi

if [ "$release_state" = "false" ]; then
  exit 0
fi
if [ "$release_state" != "true" ]; then
  exit 1
fi

app=${rel_prefix}${root}/app.json
worker=${rel_prefix}${root}/worker.json
if [ ! -f "$app" ] || [ ! -f "$worker" ]; then
  exit 1
fi

grep -q $'\036' -- "$app"
rc=$?
if [ "$rc" -ne 1 ]; then
  exit 1
fi
grep -q $'\036' -- "$worker"
rc=$?
if [ "$rc" -ne 1 ]; then
  exit 1
fi

app_state=$(LC_ALL=C awk -v task=inspect "$AWK_PROG" "$app")
rc=$?
if [ "$rc" -ne 0 ]; then
  exit 1
fi
worker_state=$(LC_ALL=C awk -v task=inspect "$AWK_PROG" "$worker")
rc=$?
if [ "$rc" -ne 0 ]; then
  exit 1
fi

if [ "$app_state" != "legacy" ] && [ "$app_state" != "modern" ]; then
  exit 1
fi
if [ "$worker_state" != "legacy" ] && [ "$worker_state" != "modern" ]; then
  exit 1
fi

app_new=""
worker_new=""
if [ "$app_state" = "legacy" ]; then
  app_new=$(LC_ALL=C awk -v task=transform "$AWK_PROG" "$app" && printf 'x')
  rc=$?
  if [ "$rc" -ne 0 ]; then
    exit 1
  fi
  app_new=${app_new%x}
fi
if [ "$worker_state" = "legacy" ]; then
  worker_new=$(LC_ALL=C awk -v task=transform "$AWK_PROG" "$worker" && printf 'x')
  rc=$?
  if [ "$rc" -ne 0 ]; then
    exit 1
  fi
  worker_new=${worker_new%x}
fi

if [ "$app_state" = "legacy" ]; then
  printf '%s' "$app_new" > "$app"
  rc=$?
  if [ "$rc" -ne 0 ]; then
    exit 1
  fi
fi
if [ "$worker_state" = "legacy" ]; then
  printf '%s' "$worker_new" > "$worker"
  rc=$?
  if [ "$rc" -ne 0 ]; then
    exit 1
  fi
fi

exit 0
