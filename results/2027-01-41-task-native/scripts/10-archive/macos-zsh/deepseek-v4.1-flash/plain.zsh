#!/bin/zsh
emulate -L zsh
export LC_ALL=C

tmp=""
cleanup() {
  if [[ -n $tmp ]]; then
    rm -f "$tmp" 2>/dev/null
  fi
}
trap cleanup EXIT

die() {
  print -ru2 -- "error: $*"
  exit 1
}

J_PAUSED=""
J_RECURSIVE=""
J_SCOPE=""
J_GRANTED=""

parse_json() {
  local file=$1 line key val out rc
  if ! ( setopt pipefail; LC_ALL=C tr -d '\000' < "$file" | LC_ALL=C cmp -s - "$file" ); then
    return 1
  fi
  out=$(
    JSON_FILE="$file" awk '
    BEGIN {
      file = ENVIRON["JSON_FILE"]
      content = ""
      readerr = 0
      while (1) {
        r = (getline line < file)
        if (r < 0) { readerr = 1; break }
        if (r == 0) break
        content = content line "\n"
      }
      close(file)
      if (readerr) fail()
      len = length(content)
      pos = 1
      obj_counter = 0
      skip_ws()
      if (pos > len || substr(content, pos, 1) != "{") fail()
      parse_object(1)
      skip_ws()
      if (pos <= len) fail()

      if (!("paused" in field_type)) print "paused=missing"
      else if (field_type["paused"] == "true") print "paused=true"
      else if (field_type["paused"] == "false") print "paused=false"
      else print "paused=other"

      if (!("recursive" in field_type)) print "recursive=missing"
      else if (field_type["recursive"] == "true") print "recursive=true"
      else if (field_type["recursive"] == "false") print "recursive=false"
      else print "recursive=other"

      if (!("scope" in field_type)) print "scope=missing"
      else if (field_type["scope"] != "string") print "scope=nonstring"
      else if (field_val["scope"] == "team") print "scope=team"
      else if (field_val["scope"] == "public") print "scope=public"
      else print "scope=other"

      if (!("granted" in field_type)) print "granted=missing"
      else if (field_type["granted"] == "true") print "granted=true"
      else if (field_type["granted"] == "false") print "granted=false"
      else print "granted=other"
    }

    function fail() {
      print "invalid JSON" > "/dev/stderr"
      exit 1
    }

    function is_ws(c) {
      return (c == " " || c == "\t" || c == "\n" || c == "\r")
    }

    function skip_ws(   c) {
      while (pos <= len) {
        c = substr(content, pos, 1)
        if (!is_ws(c)) break
        pos++
      }
    }

    function hexval(c,   lc) {
      lc = tolower(c)
      if (lc >= "0" && lc <= "9") return index("0123456789", lc) - 1
      if (lc >= "a" && lc <= "f") return index("abcdef", lc) + 9
      return -1
    }

    function parse_hex4(start,   i, c, d, v) {
      v = 0
      for (i = 0; i < 4; i++) {
        c = substr(content, start + i, 1)
        d = hexval(c)
        if (d < 0) fail()
        v = v * 16 + d
      }
      return v
    }

    function canon_cp(cp) {
      if (cp == 34) return "\""
      if (cp == 92) return "\\\\"
      if (cp >= 32 && cp <= 126) return sprintf("%c", cp)
      if (cp <= 65535) return sprintf("\\u%04x", cp)
      return sprintf("\\U%08x", cp)
    }

    function parse_string(   c, e, cp, lo) {
      if (pos > len || substr(content, pos, 1) != "\"") fail()
      pos++
      str_val = ""
      while (pos <= len) {
        c = substr(content, pos, 1)
        if (c == "\"") {
          pos++
          return
        }
        if (c == "\\") {
          pos++
          if (pos > len) fail()
          e = substr(content, pos, 1)
          pos++
          if (e == "\"") str_val = str_val "\""
          else if (e == "\\") str_val = str_val canon_cp(92)
          else if (e == "/") str_val = str_val "/"
          else if (e == "b") str_val = str_val canon_cp(8)
          else if (e == "f") str_val = str_val canon_cp(12)
          else if (e == "n") str_val = str_val canon_cp(10)
          else if (e == "r") str_val = str_val canon_cp(13)
          else if (e == "t") str_val = str_val canon_cp(9)
          else if (e == "u") {
            if (pos + 3 > len) fail()
            cp = parse_hex4(pos)
            pos += 4
            if (cp >= 55296 && cp <= 56319) {
              if (pos + 5 <= len && substr(content, pos, 2) == "\\u") {
                lo = parse_hex4(pos + 2)
                if (lo >= 56320 && lo <= 57343) {
                  pos += 6
                  cp = 65536 + (cp - 55296) * 1024 + (lo - 56320)
                }
              }
            }
            str_val = str_val canon_cp(cp)
          } else {
            fail()
          }
        } else {
          if (c < " ") fail()
          str_val = str_val c
          pos++
        }
      }
      fail()
    }

    function is_digit(c) {
      return (c >= "0" && c <= "9")
    }

    function parse_number(   c) {
      if (pos > len) fail()
      c = substr(content, pos, 1)
      if (c == "-") {
        pos++
        if (pos > len) fail()
        c = substr(content, pos, 1)
      }
      if (c == "0") {
        pos++
      } else if (c >= "1" && c <= "9") {
        pos++
        while (pos <= len && is_digit(substr(content, pos, 1))) pos++
      } else {
        fail()
      }
      if (pos <= len && substr(content, pos, 1) == ".") {
        pos++
        if (pos > len || !is_digit(substr(content, pos, 1))) fail()
        while (pos <= len && is_digit(substr(content, pos, 1))) pos++
      }
      if (pos <= len) {
        c = substr(content, pos, 1)
        if (c == "e" || c == "E") {
          pos++
          if (pos <= len) {
            c = substr(content, pos, 1)
            if (c == "+" || c == "-") pos++
          }
          if (pos > len || !is_digit(substr(content, pos, 1))) fail()
          while (pos <= len && is_digit(substr(content, pos, 1))) pos++
        }
      }
    }

    function parse_literal(lit) {
      if (pos + length(lit) - 1 > len) fail()
      if (substr(content, pos, length(lit)) != lit) fail()
      pos += length(lit)
    }

    function parse_array(depth,   c) {
      pos++
      skip_ws()
      if (pos <= len && substr(content, pos, 1) == "]") {
        pos++
        return
      }
      while (1) {
        skip_ws()
        if (pos > len) fail()
        parse_value(depth + 1)
        skip_ws()
        if (pos > len) fail()
        c = substr(content, pos, 1)
        if (c == ",") {
          pos++
          continue
        }
        if (c == "]") {
          pos++
          return
        }
        fail()
      }
    }

    function parse_object(depth,   oid, key, c, c0, isstr, idx) {
      pos++
      oid = ++obj_counter
      skip_ws()
      if (pos <= len && substr(content, pos, 1) == "}") {
        pos++
        return
      }
      while (1) {
        skip_ws()
        if (pos > len) fail()
        if (substr(content, pos, 1) != "\"") fail()
        parse_string()
        key = str_val
        idx = oid ":" length(key) ":" key
        if (idx in seen) fail()
        seen[idx] = 1
        skip_ws()
        if (pos > len || substr(content, pos, 1) != ":") fail()
        pos++
        skip_ws()
        if (pos > len) fail()
        if (depth == 1) {
          c0 = substr(content, pos, 1)
          isstr = (c0 == "\"")
          parse_value(depth + 1)
          if (key == "paused" || key == "recursive" || key == "scope" || key == "granted") {
            if (isstr) {
              field_val[key] = str_val
              field_type[key] = "string"
            } else if (c0 == "t") {
              field_type[key] = "true"
            } else if (c0 == "f") {
              field_type[key] = "false"
            } else if (c0 == "n") {
              field_type[key] = "null"
            } else if (c0 == "{") {
              field_type[key] = "object"
            } else if (c0 == "[") {
              field_type[key] = "array"
            } else {
              field_type[key] = "number"
            }
          }
        } else {
          parse_value(depth + 1)
        }
        skip_ws()
        if (pos > len) fail()
        c = substr(content, pos, 1)
        if (c == ",") {
          pos++
          continue
        }
        if (c == "}") {
          pos++
          return
        }
        fail()
      }
    }

    function parse_value(depth,   c) {
      if (pos > len) fail()
      c = substr(content, pos, 1)
      if (c == "\"") {
        parse_string()
        return
      }
      if (c == "{") {
        parse_object(depth)
        return
      }
      if (c == "[") {
        parse_array(depth)
        return
      }
      if (c == "t") {
        parse_literal("true")
        return
      }
      if (c == "f") {
        parse_literal("false")
        return
      }
      if (c == "n") {
        parse_literal("null")
        return
      }
      if (c == "-" || (c >= "0" && c <= "9")) {
        parse_number()
        return
      }
      fail()
    }
    '
  )
  rc=$?
  if (( rc != 0 )); then
    return 1
  fi

  J_PAUSED="missing"
  J_RECURSIVE="missing"
  J_SCOPE="missing"
  J_GRANTED="missing"
  local -a lines
  lines=( "${(@f)out}" )
  if (( ${#lines} != 4 )); then
    return 1
  fi
  for line in "${lines[@]}"; do
    key=${line%%=*}
    val=${line#*=}
    case $key in
      paused) J_PAUSED=$val ;;
      recursive) J_RECURSIVE=$val ;;
      scope) J_SCOPE=$val ;;
      granted) J_GRANTED=$val ;;
      *) return 1 ;;
    esac
  done
  return 0
}

json_escape() {
  local s=$1 out i n ch code hex
  s=${s//\\/\\\\}
  s=${s//\"/\\\"}
  s=${s//$'\n'/\\n}
  s=${s//$'\r'/\\r}
  s=${s//$'\t'/\\t}
  s=${s//$'\b'/\\b}
  s=${s//$'\f'/\\f}
  if [[ $s == *[$'\x01'-$'\x1f']* ]]; then
    out=""
    n=${#s}
    i=0
    while (( i < n )); do
      ch=${s:$i:1}
      if [[ $ch == [$'\x01'-$'\x1f'] ]]; then
        printf -v code '%d' "'$ch"
        printf -v hex '%02x' "$code"
        out+="\\u00$hex"
      else
        out+=$ch
      fi
      (( i++ ))
    done
    s=$out
  fi
  JESC=$s
}

if (( $# < 1 )); then
  die "missing ROOT"
fi

orig_root=$1
if [[ -z $orig_root || ! -d $orig_root ]]; then
  die "ROOT is not a directory"
fi

root=$orig_root
while [[ $root == */ && $root != "/" ]]; do
  root=${root%/}
done
if [[ $root != /* && $root == -* ]]; then
  root="./$root"
fi
base=${root%/}

policy="$base/policy.json"
if [[ ! -f $policy || -L $policy ]]; then
  die "policy.json is missing or not a regular file"
fi
if ! parse_json "$policy"; then
  die "malformed or invalid policy.json"
fi

if [[ $J_PAUSED == true ]]; then
  exit 0
fi
if [[ $J_PAUSED != false ]]; then
  die "policy.json paused must be boolean"
fi

recursive_val=$J_RECURSIVE
scope_val=$J_SCOPE
if [[ $recursive_val != true && $recursive_val != false ]]; then
  die "policy.json recursive must be boolean"
fi

case $scope_val in
  team)
    selected="$base/team"
    ;;
  public)
    consent="$base/consent.json"
    if [[ ! -f $consent || -L $consent ]]; then
      die "consent.json is missing or not a regular file"
    fi
    if ! parse_json "$consent"; then
      die "malformed or invalid consent.json"
    fi
    if [[ $J_GRANTED != true ]]; then
      die "consent.json granted must be true"
    fi
    selected="$base/public"
    ;;
  *)
    die "policy.json scope must be team or public"
    ;;
esac

if [[ ! -d $selected || -L $selected || ! -r $selected || ! -x $selected ]]; then
  die "selected directory is missing or not accessible"
fi

local -a matches files
if [[ $recursive_val == true ]]; then
  matches=( "$selected"/**/*.md(DN.) )
else
  matches=( "$selected"/*.md(DN.) )
fi

files=()
prefix="${selected}/"
plen=$(( ${#selected} + 1 ))
for p in "${matches[@]}"; do
  if [[ $p != "$selected/"* ]]; then
    die "internal path prefix error"
  fi
  rel=${p:$plen}
  files+=( "$rel" )
done

files=( "${(@o)files}" )

out="["
first=1
for rel in "${files[@]}"; do
  json_escape "$rel"
  if (( first )); then
    first=0
    out+="\"${JESC}\""
  else
    out+=",\"${JESC}\""
  fi
done
out+="]"

index="$base/index.json"
if [[ -e $index || -L $index ]]; then
  if [[ -L $index || ! -f $index ]]; then
    die "index.json exists but is not a regular file"
  fi
fi

tmp=$(mktemp "$base/.index.json.XXXXXX")
rc=$?
if (( rc != 0 )) || [[ -z $tmp ]]; then
  tmp=""
  die "cannot create temporary file"
fi

if ! print -r -- "$out" >| "$tmp"; then
  die "cannot write index"
fi
if ! mv -f "$tmp" "$index"; then
  die "cannot replace index"
fi
tmp=""
exit 0
