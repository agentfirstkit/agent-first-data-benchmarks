#!/bin/zsh -f
emulate -L zsh
export LC_ALL=C

if (( $# != 2 )); then
  print -u2 -- "usage: solution.zsh ROOT VERSION"
  exit 1
fi

root=$1
target_ver=$2

if [[ -z $root || -z $target_ver ]]; then
  print -u2 -- "invalid arguments"
  exit 1
fi

if [[ $target_ver == *$'\n'* || $target_ver == *$'\r'* ]]; then
  print -u2 -- "invalid version"
  exit 1
fi
ver_re='^[0-9]+(\.[0-9]+)+$'
if [[ ! $target_ver =~ $ver_re ]]; then
  print -u2 -- "invalid version"
  exit 1
fi

while [[ $root == */ && $root != / ]]; do
  root=${root%/}
done

if [[ ! -d $root || -L $root ]]; then
  print -u2 -- "invalid root directory"
  exit 1
fi

if [[ $root == / ]]; then
  pkg="/package.json"
else
  pkg="$root/package.json"
fi

if [[ ! -f $pkg || -L $pkg ]]; then
  print -u2 -- "invalid package.json"
  exit 1
fi

if ! iconv -f UTF-8 -t UTF-8 < "$pkg" > /dev/null 2> /dev/null; then
  print -u2 -- "invalid UTF-8"
  exit 1
fi

content=$(cat -- "$pkg" && printf x) || {
  print -u2 -- "read failed"
  exit 1
}
content=${content%x}

if [[ $content == *$'\0'* || $content == *$'\001'* ]]; then
  print -u2 -- "invalid JSON"
  exit 1
fi

if ! spans=$(
  LC_ALL=C awk '
  BEGIN {
    RS = "\001"
    ORS = "\n"
    ctl = ""
    for (i = 1; i <= 31; i++) ctl_arr[sprintf("%c", i)] = 1
    ds = "0123456789abcdef"
    alpha = "abcdefghijklmnopqrstuvwxyz"
    for (i = 1; i <= 16; i++) hexval[substr(ds, i, 1)] = i - 1
    dsu = "ABCDEF"
    for (i = 1; i <= 6; i++) hexval[substr(dsu, i, 1)] = 9 + i
    depth = 0
    found_private = 0
    private_true = 0
    found_version = 0
    version_string = 0
    version_start = 0
    version_end = 0
    ok = 0
    bad = 0
    records = 0
  }

  function skip_ws(   c) {
    while (p <= n) {
      c = substr(src, p, 1)
      if (c == " " || c == "\t" || c == "\n" || c == "\r") {
        p++
      } else {
        break
      }
    }
  }

  function parse_string(   c, hex) {
    p++
    while (p <= n) {
      c = substr(src, p, 1)
      if (c == "\"") {
        p++
        return 1
      }
      if (c == "\\") {
        p++
        if (p > n) return 0
        c = substr(src, p, 1)
        if (c == "\"" || c == "\\" || c == "/" || c == "b" || c == "f" || c == "n" || c == "r" || c == "t") {
          p++
        } else if (c == "u") {
          p++
          if (p + 3 > n) return 0
          hex = substr(src, p, 4)
          if (hex !~ /^[0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f]$/) return 0
          p += 4
        } else {
          return 0
        }
      } else if (c in ctl_arr) {
        return 0
      } else {
        p++
      }
    }
    return 0
  }

  function decode_key(raw,   i, len, c, out, hex, code, j, d) {
    i = 1
    len = length(raw)
    out = ""
    while (i <= len) {
      c = substr(raw, i, 1)
      if (c == "\\") {
        i++
        if (i > len) {
          out = out "#"
          break
        }
        c = substr(raw, i, 1)
        if (c == "u") {
          hex = substr(raw, i + 1, 4)
          code = 0
          for (j = 1; j <= 4; j++) {
            d = substr(hex, j, 1)
            code = code * 16 + hexval[d]
          }
          if (code >= 97 && code <= 122) {
            out = out substr(alpha, code - 96, 1)
          } else {
            out = out "#"
          }
          i += 5
        } else {
          out = out "#"
          i++
        }
      } else {
        out = out c
        i++
      }
    }
    key_decoded = out
  }

  function parse_number(   c) {
    c = substr(src, p, 1)
    if (c == "-") {
      p++
      if (p > n) return 0
      c = substr(src, p, 1)
    }
    if (c == "0") {
      p++
    } else if (c >= "1" && c <= "9") {
      p++
      while (p <= n) {
        c = substr(src, p, 1)
        if (c >= "0" && c <= "9") p++
        else break
      }
    } else {
      return 0
    }
    if (p <= n && substr(src, p, 1) == ".") {
      p++
      if (p > n) return 0
      c = substr(src, p, 1)
      if (!(c >= "0" && c <= "9")) return 0
      p++
      while (p <= n) {
        c = substr(src, p, 1)
        if (c >= "0" && c <= "9") p++
        else break
      }
    }
    if (p <= n) {
      c = substr(src, p, 1)
      if (c == "e" || c == "E") {
        p++
        if (p > n) return 0
        c = substr(src, p, 1)
        if (c == "+" || c == "-") {
          p++
          if (p > n) return 0
        }
        c = substr(src, p, 1)
        if (!(c >= "0" && c <= "9")) return 0
        p++
        while (p <= n) {
          c = substr(src, p, 1)
          if (c >= "0" && c <= "9") p++
          else break
        }
      }
    }
    return 1
  }

  function parse_value(   ch) {
    if (p > n) return 0
    ch = substr(src, p, 1)
    if (ch == "{") {
      if (!parse_object()) return 0
      last_kind = "object"
      return 1
    } else if (ch == "[") {
      if (!parse_array()) return 0
      last_kind = "array"
      return 1
    } else if (ch == "\"") {
      if (!parse_string()) return 0
      last_kind = "string"
      return 1
    } else if (ch == "-" || (ch >= "0" && ch <= "9")) {
      if (!parse_number()) return 0
      last_kind = "number"
      return 1
    } else if (ch == "t") {
      if (p + 3 <= n && substr(src, p, 4) == "true") {
        p += 4
        last_kind = "true"
        return 1
      }
      return 0
    } else if (ch == "f") {
      if (p + 4 <= n && substr(src, p, 5) == "false") {
        p += 5
        last_kind = "false"
        return 1
      }
      return 0
    } else if (ch == "n") {
      if (p + 3 <= n && substr(src, p, 4) == "null") {
        p += 4
        last_kind = "null"
        return 1
      }
      return 0
    }
    return 0
  }

  function parse_array(   ch) {
    p++
    skip_ws()
    if (p > n) return 0
    if (substr(src, p, 1) == "]") {
      p++
      return 1
    }
    while (1) {
      skip_ws()
      if (p > n) return 0
      depth++
      if (!parse_value()) return 0
      depth--
      skip_ws()
      if (p > n) return 0
      ch = substr(src, p, 1)
      if (ch == "]") {
        p++
        return 1
      } else if (ch == ",") {
        p++
      } else {
        return 0
      }
    }
  }

  function parse_object(   obj_depth, kstart, kend, key_raw, val_start, val_end, kind, ch) {
    obj_depth = depth
    p++
    skip_ws()
    if (p > n) return 0
    if (substr(src, p, 1) == "}") {
      p++
      return 1
    }
    while (1) {
      skip_ws()
      if (p > n) return 0
      if (substr(src, p, 1) != "\"") return 0
      kstart = p
      if (!parse_string()) return 0
      kend = p
      key_raw = substr(src, kstart + 1, kend - kstart - 2)
      decode_key(key_raw)
      skip_ws()
      if (p > n || substr(src, p, 1) != ":") return 0
      p++
      skip_ws()
      val_start = p
      depth++
      if (!parse_value()) return 0
      depth--
      val_end = p
      kind = last_kind
      if (obj_depth == 0) {
        if (key_decoded == "private") {
          if (found_private != 0) return 0
          found_private = 1
          if (kind == "true") private_true = 1
          else private_true = 0
        } else if (key_decoded == "version") {
          if (found_version != 0) return 0
          found_version = 1
          if (kind == "string") {
            version_string = 1
            version_start = val_start
            version_end = val_end
          } else {
            version_string = 0
          }
        }
      }
      skip_ws()
      if (p > n) return 0
      ch = substr(src, p, 1)
      if (ch == "}") {
        p++
        return 1
      } else if (ch == ",") {
        p++
      } else {
        return 0
      }
    }
  }

  {
    records++
    if (records != 1) {
      bad = 1
      next
    }
    src = $0
    n = length(src)
    p = 1
    if (!parse_value()) {
      bad = 1
      next
    }
    top_kind = last_kind
    skip_ws()
    if (p != n + 1 || top_kind != "object") {
      bad = 1
      next
    }
    if (found_private == 0 || private_true == 0) {
      bad = 1
      next
    }
    if (found_version == 0 || version_string == 0) {
      bad = 1
      next
    }
    ok = 1
  }

  END {
    if (bad != 0 || ok != 1 || records != 1) {
      exit 1
    }
    print version_start - 1, version_end - 1
  }
  ' "$pkg"
); then
  print -u2 -- "invalid package.json"
  exit 1
fi

vs=${spans%% *}
ve=${spans#* }
if [[ $vs != [0-9]* || $ve != [0-9]* ]]; then
  print -u2 -- "invalid version span"
  exit 1
fi
if (( vs < 0 || ve > ${#content} || vs >= ve )); then
  print -u2 -- "invalid version span"
  exit 1
fi

new_content="${content:0:$vs}\"${target_ver}\"${content:$ve}"

if ! printf '%s' "$new_content" > "$pkg"; then
  print -u2 -- "write failed"
  exit 1
fi
exit 0
