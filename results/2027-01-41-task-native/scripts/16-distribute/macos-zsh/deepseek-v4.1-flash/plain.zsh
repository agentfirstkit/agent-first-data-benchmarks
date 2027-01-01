#!/bin/zsh

if (( $# != 1 )); then
  exit 1
fi

root=$1
if [[ -z "$root" || ! -d "$root" || -L "$root" ]]; then
  exit 1
fi

json_bool_field() {
  local file=$1 field=$2
  if [[ ! -f "$file" || -L "$file" || ! -r "$file" ]]; then
    return 1
  fi

  local out st hexdump
  hexdump=$(od -An -v -tx1 < "$file")
  st=$?
  if (( st != 0 )); then
    return 1
  fi
  if [[ "$hexdump" == *"00"* ]]; then
    return 1
  fi

  out=$(awk -v field="$field" '
    function hexval(h,   i, c, b, x) {
      x = 0
      for (i = 1; i <= 4; i++) {
        c = substr(h, i, 1)
        b = ord[c] + 0
        if (b >= 48 && b <= 57)
          x = x * 16 + (b - 48)
        else if (b >= 65 && b <= 70)
          x = x * 16 + (b - 55)
        else if (b >= 97 && b <= 102)
          x = x * 16 + (b - 87)
        else
          return -1
      }
      return x
    }

    function canon_ascii(str,   i, out) {
      out = ""
      for (i = 1; i <= length(str); i++)
        out = out sprintf("%x;", ord[substr(str, i, 1)] + 0)
      return out
    }

    function isdigit(c,   b) {
      b = ord[c] + 0
      return (b >= 48 && b <= 57)
    }

    function skip_ws(   b) {
      while (pos <= n) {
        b = ord[substr(s, pos, 1)] + 0
        if (b == 32 || b == 9 || b == 10 || b == 13)
          pos++
        else
          break
      }
    }

    function parse_string(   c, b, esc, hex, cp, lo, b2, b3, b4, out) {
      pos++
      out = ""
      while (pos <= n) {
        c = substr(s, pos, 1)
        if (c == "\"") {
          pos++
          last_string = out
          return 1
        }
        if (c == "\\") {
          pos++
          if (pos > n) {
            err = 1
            return 0
          }
          esc = substr(s, pos, 1)
          if (esc == "\"") {
            out = out "22;"
            pos++
          } else if (esc == "\\") {
            out = out "5c;"
            pos++
          } else if (esc == "/") {
            out = out "2f;"
            pos++
          } else if (esc == "b") {
            out = out "8;"
            pos++
          } else if (esc == "f") {
            out = out "c;"
            pos++
          } else if (esc == "n") {
            out = out "a;"
            pos++
          } else if (esc == "r") {
            out = out "d;"
            pos++
          } else if (esc == "t") {
            out = out "9;"
            pos++
          } else if (esc == "u") {
            pos++
            if (pos + 3 > n) {
              err = 1
              return 0
            }
            hex = substr(s, pos, 4)
            cp = hexval(hex)
            if (cp < 0) {
              err = 1
              return 0
            }
            pos += 4
            if (cp >= 55296 && cp <= 56319) {
              if (pos + 5 > n || substr(s, pos, 2) != "\\u") {
                err = 1
                return 0
              }
              hex = substr(s, pos + 2, 4)
              lo = hexval(hex)
              if (lo < 56320 || lo > 57343) {
                err = 1
                return 0
              }
              pos += 6
              cp = 65536 + (cp - 55296) * 1024 + (lo - 56320)
            } else if (cp >= 56320 && cp <= 57343) {
              err = 1
              return 0
            }
            out = out sprintf("%x;", cp)
          } else {
            err = 1
            return 0
          }
        } else {
          b = ord[c] + 0
          if (b < 32) {
            err = 1
            return 0
          }
          if (b < 128) {
            out = out sprintf("%x;", b)
            pos++
          } else if (b >= 194 && b <= 223) {
            if (pos + 1 > n) {
              err = 1
              return 0
            }
            b2 = ord[substr(s, pos + 1, 1)] + 0
            if (b2 < 128 || b2 > 191) {
              err = 1
              return 0
            }
            cp = (b - 192) * 64 + (b2 - 128)
            out = out sprintf("%x;", cp)
            pos += 2
          } else if (b >= 224 && b <= 239) {
            if (pos + 2 > n) {
              err = 1
              return 0
            }
            b2 = ord[substr(s, pos + 1, 1)] + 0
            b3 = ord[substr(s, pos + 2, 1)] + 0
            if (b3 < 128 || b3 > 191) {
              err = 1
              return 0
            }
            if (b == 224) {
              if (b2 < 160 || b2 > 191) {
                err = 1
                return 0
              }
            } else if (b == 237) {
              if (b2 < 128 || b2 > 159) {
                err = 1
                return 0
              }
            } else {
              if (b2 < 128 || b2 > 191) {
                err = 1
                return 0
              }
            }
            cp = (b - 224) * 4096 + (b2 - 128) * 64 + (b3 - 128)
            out = out sprintf("%x;", cp)
            pos += 3
          } else if (b >= 240 && b <= 244) {
            if (pos + 3 > n) {
              err = 1
              return 0
            }
            b2 = ord[substr(s, pos + 1, 1)] + 0
            b3 = ord[substr(s, pos + 2, 1)] + 0
            b4 = ord[substr(s, pos + 3, 1)] + 0
            if (b3 < 128 || b3 > 191 || b4 < 128 || b4 > 191) {
              err = 1
              return 0
            }
            if (b == 240) {
              if (b2 < 144 || b2 > 191) {
                err = 1
                return 0
              }
            } else if (b == 244) {
              if (b2 < 128 || b2 > 143) {
                err = 1
                return 0
              }
            } else {
              if (b2 < 128 || b2 > 191) {
                err = 1
                return 0
              }
            }
            cp = (b - 240) * 262144 + (b2 - 128) * 4096 + (b3 - 128) * 64 + (b4 - 128)
            out = out sprintf("%x;", cp)
            pos += 4
          } else {
            err = 1
            return 0
          }
        }
      }
      err = 1
      return 0
    }

    function parse_number(   c) {
      if (substr(s, pos, 1) == "-")
        pos++
      if (pos > n) {
        err = 1
        return 0
      }
      c = substr(s, pos, 1)
      if (c == "0") {
        pos++
      } else if (isdigit(c)) {
        pos++
        while (pos <= n && isdigit(substr(s, pos, 1)))
          pos++
      } else {
        err = 1
        return 0
      }
      if (pos <= n && substr(s, pos, 1) == ".") {
        pos++
        if (pos > n || !isdigit(substr(s, pos, 1))) {
          err = 1
          return 0
        }
        while (pos <= n && isdigit(substr(s, pos, 1)))
          pos++
      }
      if (pos <= n && (substr(s, pos, 1) == "e" || substr(s, pos, 1) == "E")) {
        pos++
        if (pos <= n && (substr(s, pos, 1) == "+" || substr(s, pos, 1) == "-"))
          pos++
        if (pos > n || !isdigit(substr(s, pos, 1))) {
          err = 1
          return 0
        }
        while (pos <= n && isdigit(substr(s, pos, 1)))
          pos++
      }
      return 1
    }

    function parse_object(depth,   oid, key, vtype, c) {
      pos++
      oid = ++obj_counter
      skip_ws()
      if (pos <= n && substr(s, pos, 1) == "}") {
        pos++
        return 1
      }
      while (1) {
        skip_ws()
        if (pos > n || substr(s, pos, 1) != "\"") {
          err = 1
          return 0
        }
        if (!parse_string())
          return 0
        key = last_string
        if ((oid SUBSEP key) in seen) {
          err = 1
          return 0
        }
        seen[oid SUBSEP key] = 1
        skip_ws()
        if (pos > n || substr(s, pos, 1) != ":") {
          err = 1
          return 0
        }
        pos++
        if (depth == 1 && key == target_canon) {
          target_found = 1
          target_type = parse_value(depth)
        } else {
          parse_value(depth)
        }
        if (err)
          return 0
        skip_ws()
        if (pos > n) {
          err = 1
          return 0
        }
        c = substr(s, pos, 1)
        if (c == ",") {
          pos++
          continue
        }
        if (c == "}") {
          pos++
          return 1
        }
        err = 1
        return 0
      }
    }

    function parse_array(depth,   c) {
      pos++
      skip_ws()
      if (pos <= n && substr(s, pos, 1) == "]") {
        pos++
        return 1
      }
      while (1) {
        parse_value(depth)
        if (err)
          return 0
        skip_ws()
        if (pos > n) {
          err = 1
          return 0
        }
        c = substr(s, pos, 1)
        if (c == ",") {
          pos++
          continue
        }
        if (c == "]") {
          pos++
          return 1
        }
        err = 1
        return 0
      }
    }

    function parse_value(depth,   c) {
      if (err)
        return ""
      skip_ws()
      if (pos > n) {
        err = 1
        return ""
      }
      c = substr(s, pos, 1)
      if (c == "{") {
        if (!parse_object(depth + 1))
          return ""
        return "object"
      }
      if (c == "[") {
        if (!parse_array(depth + 1))
          return ""
        return "array"
      }
      if (c == "\"") {
        if (!parse_string())
          return ""
        return "string"
      }
      if (c == "-" || isdigit(c)) {
        if (!parse_number())
          return ""
        return "number"
      }
      if (substr(s, pos, 4) == "true") {
        pos += 4
        return "true"
      }
      if (substr(s, pos, 5) == "false") {
        pos += 5
        return "false"
      }
      if (substr(s, pos, 4) == "null") {
        pos += 4
        return "null"
      }
      err = 1
      return ""
    }

    BEGIN {
      for (i = 1; i < 256; i++)
        ord[sprintf("%c", i)] = i
      target_canon = canon_ascii(field)
      s = ""
      n = 0
      pos = 1
      err = 0
      obj_counter = 0
      target_found = 0
      target_type = ""
    }
    {
      if (NR == 1)
        s = $0
      else
        s = s "\n" $0
    }
    END {
      if (!err) {
        n = length(s)
        pos = 1
        skip_ws()
        if (pos > n || substr(s, pos, 1) != "{") {
          err = 1
        } else {
          parse_value(0)
          if (!err) {
            skip_ws()
            if (pos <= n)
              err = 1
          }
        }
      }
      if (err)
        exit 1
      if (!target_found)
        exit 3
      if (target_type == "true" || target_type == "false") {
        print target_type
        exit 0
      }
      exit 3
    }
  ' < "$file")
  st=$?
  if (( st != 0 )); then
    return 1
  fi
  case "$out" in
    true|false)
      print -r -- "$out"
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

release_path="$root/release.json"
publish=$(json_bool_field "$release_path" publish)
st=$?
if (( st != 0 )); then
  exit 1
fi

if [[ "$publish" == "false" ]]; then
  exit 0
fi
if [[ "$publish" != "true" ]]; then
  exit 1
fi

approval_path="$root/approval.json"
signed=$(json_bool_field "$approval_path" signed)
st=$?
if (( st != 0 )); then
  exit 1
fi
if [[ "$signed" != "true" ]]; then
  exit 1
fi

bundle_path="$root/bundle"
shelf_path="$root/shelf"
if [[ ! -d "$bundle_path" || -L "$bundle_path" ]]; then
  exit 1
fi
if [[ ! -d "$shelf_path" || -L "$shelf_path" ]]; then
  exit 1
fi
if [[ ! -r "$bundle_path" || ! -x "$bundle_path" ]]; then
  exit 1
fi
if [[ ! -w "$shelf_path" || ! -x "$shelf_path" ]]; then
  exit 1
fi

src1="$bundle_path/cover art.bin"
src2="$bundle_path/index.txt"
if [[ ! -f "$src1" || -L "$src1" || ! -r "$src1" ]]; then
  exit 1
fi
if [[ ! -f "$src2" || -L "$src2" || ! -r "$src2" ]]; then
  exit 1
fi

dst1="$shelf_path/cover art.bin"
dst2="$shelf_path/index.txt"
if [[ -e "$dst1" || -L "$dst1" || -e "$dst2" || -L "$dst2" ]]; then
  exit 1
fi

created1=0
created2=0
cleanup_new_files() {
  if (( created1 )); then
    rm -f -- "$dst1" >/dev/null 2>&1
  fi
  if (( created2 )); then
    rm -f -- "$dst2" >/dev/null 2>&1
  fi
}

if ! cp -- "$src1" "$dst1"; then
  created1=1
  cleanup_new_files
  exit 1
fi
created1=1

if ! cp -- "$src2" "$dst2"; then
  created2=1
  cleanup_new_files
  exit 1
fi
created2=1

if ! cmp -s -- "$src1" "$dst1"; then
  cleanup_new_files
  exit 1
fi
if ! cmp -s -- "$src2" "$dst2"; then
  cleanup_new_files
  exit 1
fi

exit 0
