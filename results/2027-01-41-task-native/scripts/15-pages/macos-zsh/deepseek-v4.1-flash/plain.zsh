#!/bin/zsh -f
emulate -L zsh
setopt pipe_fail

if (( $# < 1 )); then
  print -u2 -- "usage: solution.zsh ROOT"
  exit 1
fi
root=$1

# Validate ROOT and the input/target paths before touching anything.
if [[ -z $root || -L $root || ! -d $root ]]; then
  print -u2 -- "invalid ROOT"
  exit 1
fi
feed="$root/feed.jsonl"
target="$root/names.json"

if [[ -L $feed || ! -f $feed ]]; then
  print -u2 -- "feed.jsonl is not a regular file"
  exit 1
fi
if [[ ! -s $feed ]]; then
  print -u2 -- "feed.jsonl is empty"
  exit 1
fi
if [[ -e $target || -L $target ]]; then
  if [[ -L $target || ! -f $target ]]; then
    print -u2 -- "names.json is not a regular file"
    exit 1
  fi
fi

# Raw NUL bytes are not valid UTF-8 JSON text and cannot pass through awk.
if ! LC_ALL=C tr -d '\000' < "$feed" | cmp -s - "$feed"; then
  print -u2 -- "feed.jsonl contains a NUL byte"
  exit 1
fi

# Validate the complete feed and emit one lowercase hex line per distinct
# active name. No filesystem changes are made in this phase.
hex_raw=$(LC_ALL=C awk '
function seterr(msg) {
  PERR = 1
  if (!failed) {
    failed = 1
    errmsg = msg
  }
}
function hexval(c,   b) {
  b = ORD[c]
  if (b >= 48 && b <= 57) return b - 48
  if (b >= 65 && b <= 70) return b - 55
  if (b >= 97 && b <= 102) return b - 87
  return -1
}
function read_hex4(   i, d, v) {
  if (pos + 3 > L) {
    seterr("truncated unicode escape")
    return 0
  }
  v = 0
  for (i = 0; i < 4; i++) {
    d = hexval(substr(src, pos + i, 1))
    if (d < 0) {
      seterr("invalid unicode escape")
      return 0
    }
    v = v * 16 + d
  }
  pos += 4
  return v
}
function cp_hex(cp) {
  if (cp < 128) {
    return sprintf("%02x", cp)
  } else if (cp < 2048) {
    return sprintf("%02x%02x", 192 + int(cp / 64), 128 + (cp % 64))
  } else if (cp < 65536) {
    return sprintf("%02x%02x%02x", 224 + int(cp / 4096), 128 + int((cp % 4096) / 64), 128 + (cp % 64))
  } else {
    return sprintf("%02x%02x%02x%02x", 240 + int(cp / 262144), 128 + int((cp % 262144) / 4096), 128 + int((cp % 4096) / 64), 128 + (cp % 64))
  }
}
function skip_ws(   b) {
  while (pos <= L) {
    b = ORD[substr(src, pos, 1)]
    if (b == 32 || b == 9 || b == 10 || b == 13) {
      pos++
    } else {
      break
    }
  }
}
function parse_string(   c, b, b2, b3, b4, u1, u2, cp) {
  STRHEX = ""
  if (PERR) return
  if (pos > L || substr(src, pos, 1) != "\"") {
    seterr("expected string")
    return
  }
  pos++
  while (1) {
    if (pos > L) {
      seterr("unterminated string")
      return
    }
    c = substr(src, pos, 1)
    b = ORD[c]
    if (b == 34) {
      pos++
      return
    }
    if (b == 92) {
      pos++
      if (pos > L) {
        seterr("truncated escape")
        return
      }
      c = substr(src, pos, 1)
      b = ORD[c]
      if (b == 34) {
        STRHEX = STRHEX "22"
        pos++
      } else if (b == 92) {
        STRHEX = STRHEX "5c"
        pos++
      } else if (b == 47) {
        STRHEX = STRHEX "2f"
        pos++
      } else if (b == 98) {
        STRHEX = STRHEX "08"
        pos++
      } else if (b == 102) {
        STRHEX = STRHEX "0c"
        pos++
      } else if (b == 110) {
        STRHEX = STRHEX "0a"
        pos++
      } else if (b == 114) {
        STRHEX = STRHEX "0d"
        pos++
      } else if (b == 116) {
        STRHEX = STRHEX "09"
        pos++
      } else if (b == 117) {
        pos++
        u1 = read_hex4()
        if (PERR) return
        if (u1 >= 55296 && u1 <= 56319) {
          if (pos + 1 > L || substr(src, pos, 1) != "\\" || substr(src, pos + 1, 1) != "u") {
            seterr("lone high surrogate")
            return
          }
          pos += 2
          u2 = read_hex4()
          if (PERR) return
          if (u2 < 56320 || u2 > 57343) {
            seterr("invalid low surrogate")
            return
          }
          cp = 65536 + (u1 - 55296) * 1024 + (u2 - 56320)
          STRHEX = STRHEX cp_hex(cp)
        } else if (u1 >= 56320 && u1 <= 57343) {
          seterr("lone low surrogate")
          return
        } else {
          STRHEX = STRHEX cp_hex(u1)
        }
      } else {
        seterr("invalid escape")
        return
      }
      continue
    }
    if (b < 32) {
      seterr("unescaped control character")
      return
    }
    if (b < 128) {
      STRHEX = STRHEX sprintf("%02x", b)
      pos++
      continue
    }
    if (b >= 194 && b <= 223) {
      if (pos + 1 > L) {
        seterr("truncated UTF-8")
        return
      }
      b2 = ORD[substr(src, pos + 1, 1)]
      if (b2 < 128 || b2 > 191) {
        seterr("invalid UTF-8")
        return
      }
      STRHEX = STRHEX sprintf("%02x%02x", b, b2)
      pos += 2
      continue
    }
    if (b == 224) {
      if (pos + 2 > L) {
        seterr("truncated UTF-8")
        return
      }
      b2 = ORD[substr(src, pos + 1, 1)]
      b3 = ORD[substr(src, pos + 2, 1)]
      if (b2 < 160 || b2 > 191 || b3 < 128 || b3 > 191) {
        seterr("invalid UTF-8")
        return
      }
      STRHEX = STRHEX sprintf("%02x%02x%02x", b, b2, b3)
      pos += 3
      continue
    }
    if ((b >= 225 && b <= 236) || (b >= 238 && b <= 239)) {
      if (pos + 2 > L) {
        seterr("truncated UTF-8")
        return
      }
      b2 = ORD[substr(src, pos + 1, 1)]
      b3 = ORD[substr(src, pos + 2, 1)]
      if (b2 < 128 || b2 > 191 || b3 < 128 || b3 > 191) {
        seterr("invalid UTF-8")
        return
      }
      STRHEX = STRHEX sprintf("%02x%02x%02x", b, b2, b3)
      pos += 3
      continue
    }
    if (b == 237) {
      if (pos + 2 > L) {
        seterr("truncated UTF-8")
        return
      }
      b2 = ORD[substr(src, pos + 1, 1)]
      b3 = ORD[substr(src, pos + 2, 1)]
      if (b2 < 128 || b2 > 159 || b3 < 128 || b3 > 191) {
        seterr("invalid UTF-8")
        return
      }
      STRHEX = STRHEX sprintf("%02x%02x%02x", b, b2, b3)
      pos += 3
      continue
    }
    if (b == 240) {
      if (pos + 3 > L) {
        seterr("truncated UTF-8")
        return
      }
      b2 = ORD[substr(src, pos + 1, 1)]
      b3 = ORD[substr(src, pos + 2, 1)]
      b4 = ORD[substr(src, pos + 3, 1)]
      if (b2 < 144 || b2 > 191 || b3 < 128 || b3 > 191 || b4 < 128 || b4 > 191) {
        seterr("invalid UTF-8")
        return
      }
      STRHEX = STRHEX sprintf("%02x%02x%02x%02x", b, b2, b3, b4)
      pos += 4
      continue
    }
    if (b >= 241 && b <= 243) {
      if (pos + 3 > L) {
        seterr("truncated UTF-8")
        return
      }
      b2 = ORD[substr(src, pos + 1, 1)]
      b3 = ORD[substr(src, pos + 2, 1)]
      b4 = ORD[substr(src, pos + 3, 1)]
      if (b2 < 128 || b2 > 191 || b3 < 128 || b3 > 191 || b4 < 128 || b4 > 191) {
        seterr("invalid UTF-8")
        return
      }
      STRHEX = STRHEX sprintf("%02x%02x%02x%02x", b, b2, b3, b4)
      pos += 4
      continue
    }
    if (b == 244) {
      if (pos + 3 > L) {
        seterr("truncated UTF-8")
        return
      }
      b2 = ORD[substr(src, pos + 1, 1)]
      b3 = ORD[substr(src, pos + 2, 1)]
      b4 = ORD[substr(src, pos + 3, 1)]
      if (b2 < 128 || b2 > 143 || b3 < 128 || b3 > 191 || b4 < 128 || b4 > 191) {
        seterr("invalid UTF-8")
        return
      }
      STRHEX = STRHEX sprintf("%02x%02x%02x%02x", b, b2, b3, b4)
      pos += 4
      continue
    }
    seterr("invalid UTF-8")
    return
  }
}
function expect_lit(s) {
  if (pos + length(s) - 1 > L || substr(src, pos, length(s)) != s) {
    seterr("invalid literal")
    return
  }
  pos += length(s)
}
function parse_number(   c, b) {
  if (pos <= L && substr(src, pos, 1) == "-") pos++
  if (pos > L) {
    seterr("invalid number")
    return
  }
  c = substr(src, pos, 1)
  b = ORD[c]
  if (b == 48) {
    pos++
    if (pos <= L) {
      b = ORD[substr(src, pos, 1)]
      if (b >= 48 && b <= 57) {
        seterr("leading zero in number")
        return
      }
    }
  } else if (b >= 49 && b <= 57) {
    while (pos <= L) {
      b = ORD[substr(src, pos, 1)]
      if (b >= 48 && b <= 57) pos++
      else break
    }
  } else {
    seterr("invalid number")
    return
  }
  if (pos <= L && substr(src, pos, 1) == ".") {
    pos++
    if (pos > L) {
      seterr("invalid number")
      return
    }
    b = ORD[substr(src, pos, 1)]
    if (b < 48 || b > 57) {
      seterr("invalid number")
      return
    }
    while (pos <= L) {
      b = ORD[substr(src, pos, 1)]
      if (b >= 48 && b <= 57) pos++
      else break
    }
  }
  if (pos <= L && (substr(src, pos, 1) == "e" || substr(src, pos, 1) == "E")) {
    pos++
    if (pos <= L && (substr(src, pos, 1) == "+" || substr(src, pos, 1) == "-")) pos++
    if (pos > L) {
      seterr("invalid number")
      return
    }
    b = ORD[substr(src, pos, 1)]
    if (b < 48 || b > 57) {
      seterr("invalid number")
      return
    }
    while (pos <= L) {
      b = ORD[substr(src, pos, 1)]
      if (b >= 48 && b <= 57) pos++
      else break
    }
  }
}
function parse_object(   oid, keyhex, c) {
  if (pos > L || substr(src, pos, 1) != "{") {
    seterr("expected object")
    return
  }
  pos++
  oid = ++OBJID
  skip_ws()
  if (pos > L) {
    seterr("truncated object")
    return
  }
  if (substr(src, pos, 1) == "}") {
    pos++
    return
  }
  while (!PERR) {
    skip_ws()
    if (pos > L || substr(src, pos, 1) != "\"") {
      seterr("expected object key")
      return
    }
    parse_string()
    if (PERR) return
    keyhex = STRHEX
    if ((oid SUBSEP keyhex) in SEEN) {
      seterr("duplicate object key")
      return
    }
    SEEN[oid SUBSEP keyhex] = 1
    skip_ws()
    if (pos > L || substr(src, pos, 1) != ":") {
      seterr("expected colon")
      return
    }
    pos++
    parse_value()
    if (PERR) return
    skip_ws()
    if (pos > L) {
      seterr("truncated object")
      return
    }
    c = substr(src, pos, 1)
    if (c == ",") {
      pos++
      continue
    }
    if (c == "}") {
      pos++
      return
    }
    seterr("expected comma or close object")
    return
  }
}
function parse_array(   c) {
  if (pos > L || substr(src, pos, 1) != "[") {
    seterr("expected array")
    return
  }
  pos++
  skip_ws()
  if (pos > L) {
    seterr("truncated array")
    return
  }
  if (substr(src, pos, 1) == "]") {
    pos++
    return
  }
  while (!PERR) {
    parse_value()
    if (PERR) return
    skip_ws()
    if (pos > L) {
      seterr("truncated array")
      return
    }
    c = substr(src, pos, 1)
    if (c == ",") {
      pos++
      continue
    }
    if (c == "]") {
      pos++
      return
    }
    seterr("expected comma or close array")
    return
  }
}
function parse_value(   c, b) {
  if (PERR) return
  skip_ws()
  if (pos > L) {
    seterr("expected value")
    return
  }
  c = substr(src, pos, 1)
  b = ORD[c]
  if (b == 34) {
    parse_string()
    if (PERR) return
    VAL_TYPE = "s"
    VAL_HEX = STRHEX
    return
  }
  if (b == 123) {
    parse_object()
    if (PERR) return
    VAL_TYPE = "o"
    return
  }
  if (b == 91) {
    parse_array()
    if (PERR) return
    VAL_TYPE = "a"
    return
  }
  if (b == 116) {
    expect_lit("true")
    if (PERR) return
    VAL_TYPE = "b"
    VAL_BOOL = 1
    return
  }
  if (b == 102) {
    expect_lit("false")
    if (PERR) return
    VAL_TYPE = "b"
    VAL_BOOL = 0
    return
  }
  if (b == 110) {
    expect_lit("null")
    if (PERR) return
    VAL_TYPE = "z"
    return
  }
  if (b == 45 || (b >= 48 && b <= 57)) {
    parse_number()
    if (PERR) return
    VAL_TYPE = "n"
    return
  }
  seterr("invalid value")
}
function parse_line_pass1(   oid, keyhex, c) {
  pos = 1
  PERR = 0
  kind_hex = ""
  kind_seen = 0
  split("", TOPKEY)
  skip_ws()
  if (pos > L || substr(src, pos, 1) != "{") {
    seterr("line is not a JSON object")
    return
  }
  pos++
  oid = ++OBJID
  skip_ws()
  if (pos > L) {
    seterr("truncated object")
    return
  }
  if (substr(src, pos, 1) == "}") {
    pos++
  } else {
    while (!PERR) {
      skip_ws()
      if (pos > L || substr(src, pos, 1) != "\"") {
        seterr("expected object key")
        return
      }
      parse_string()
      if (PERR) return
      keyhex = STRHEX
      if ((oid SUBSEP keyhex) in SEEN) {
        seterr("duplicate object key")
        return
      }
      SEEN[oid SUBSEP keyhex] = 1
      TOPKEY[keyhex] = 1
      skip_ws()
      if (pos > L || substr(src, pos, 1) != ":") {
        seterr("expected colon")
        return
      }
      pos++
      if (keyhex == KIND_HEX) {
        parse_value()
        if (PERR) return
        if (VAL_TYPE != "s") {
          seterr("kind is not a string")
          return
        }
        kind_seen = 1
        kind_hex = VAL_HEX
      } else {
        parse_value()
        if (PERR) return
      }
      skip_ws()
      if (pos > L) {
        seterr("truncated object")
        return
      }
      c = substr(src, pos, 1)
      if (c == ",") {
        pos++
        continue
      }
      if (c == "}") {
        pos++
        break
      }
      seterr("expected comma or close object")
      return
    }
  }
  if (PERR) return
  skip_ws()
  if (pos <= L) {
    seterr("trailing input on line")
    return
  }
}
function parse_line_data(   oid, keyhex, c, found) {
  pos = 1
  PERR = 0
  found = 0
  skip_ws()
  if (pos > L || substr(src, pos, 1) != "{") {
    seterr("line is not a JSON object")
    return
  }
  pos++
  oid = ++OBJID
  skip_ws()
  if (pos > L) {
    seterr("truncated object")
    return
  }
  if (substr(src, pos, 1) == "}") {
    pos++
  } else {
    while (!PERR) {
      skip_ws()
      if (pos > L || substr(src, pos, 1) != "\"") {
        seterr("expected object key")
        return
      }
      parse_string()
      if (PERR) return
      keyhex = STRHEX
      if ((oid SUBSEP keyhex) in SEEN) {
        seterr("duplicate object key")
        return
      }
      SEEN[oid SUBSEP keyhex] = 1
      skip_ws()
      if (pos > L || substr(src, pos, 1) != ":") {
        seterr("expected colon")
        return
      }
      pos++
      if (keyhex == DATA_HEX) {
        parse_data_payload()
        if (PERR) return
        found = 1
      } else {
        parse_value()
        if (PERR) return
      }
      skip_ws()
      if (pos > L) {
        seterr("truncated object")
        return
      }
      c = substr(src, pos, 1)
      if (c == ",") {
        pos++
        continue
      }
      if (c == "}") {
        pos++
        break
      }
      seterr("expected comma or close object")
      return
    }
  }
  if (PERR) return
  skip_ws()
  if (pos <= L) {
    seterr("trailing input on line")
    return
  }
  if (!found) {
    seterr("missing data payload")
  }
}
function parse_data_payload(   oid, keyhex, c, rows_seen) {
  skip_ws()
  if (pos > L || substr(src, pos, 1) != "{") {
    seterr("data payload is not an object")
    return
  }
  pos++
  oid = ++OBJID
  rows_seen = 0
  skip_ws()
  if (pos > L) {
    seterr("truncated data payload")
    return
  }
  if (substr(src, pos, 1) == "}") {
    pos++
  } else {
    while (!PERR) {
      skip_ws()
      if (pos > L || substr(src, pos, 1) != "\"") {
        seterr("expected object key")
        return
      }
      parse_string()
      if (PERR) return
      keyhex = STRHEX
      if ((oid SUBSEP keyhex) in SEEN) {
        seterr("duplicate object key")
        return
      }
      SEEN[oid SUBSEP keyhex] = 1
      skip_ws()
      if (pos > L || substr(src, pos, 1) != ":") {
        seterr("expected colon")
        return
      }
      pos++
      if (keyhex == ROWS_HEX) {
        parse_rows_array()
        if (PERR) return
        rows_seen = 1
      } else {
        parse_value()
        if (PERR) return
      }
      skip_ws()
      if (pos > L) {
        seterr("truncated data payload")
        return
      }
      c = substr(src, pos, 1)
      if (c == ",") {
        pos++
        continue
      }
      if (c == "}") {
        pos++
        break
      }
      seterr("expected comma or close object")
      return
    }
  }
  if (PERR) return
  if (!rows_seen) {
    seterr("missing rows")
  }
}
function parse_rows_array(   c) {
  skip_ws()
  if (pos > L || substr(src, pos, 1) != "[") {
    seterr("rows is not an array")
    return
  }
  pos++
  skip_ws()
  if (pos > L) {
    seterr("truncated rows array")
    return
  }
  if (substr(src, pos, 1) == "]") {
    pos++
    return
  }
  while (!PERR) {
    parse_row()
    if (PERR) return
    skip_ws()
    if (pos > L) {
      seterr("truncated rows array")
      return
    }
    c = substr(src, pos, 1)
    if (c == ",") {
      pos++
      continue
    }
    if (c == "]") {
      pos++
      return
    }
    seterr("expected comma or close rows")
    return
  }
}
function parse_row(   oid, keyhex, c, active_seen, active_val, name_seen, name_hex) {
  skip_ws()
  if (pos > L || substr(src, pos, 1) != "{") {
    seterr("row is not an object")
    return
  }
  pos++
  oid = ++OBJID
  active_seen = 0
  active_val = 0
  name_seen = 0
  name_hex = ""
  skip_ws()
  if (pos > L) {
    seterr("truncated row")
    return
  }
  if (substr(src, pos, 1) == "}") {
    pos++
  } else {
    while (!PERR) {
      skip_ws()
      if (pos > L || substr(src, pos, 1) != "\"") {
        seterr("expected object key")
        return
      }
      parse_string()
      if (PERR) return
      keyhex = STRHEX
      if ((oid SUBSEP keyhex) in SEEN) {
        seterr("duplicate object key")
        return
      }
      SEEN[oid SUBSEP keyhex] = 1
      skip_ws()
      if (pos > L || substr(src, pos, 1) != ":") {
        seterr("expected colon")
        return
      }
      pos++
      if (keyhex == ACTIVE_HEX) {
        parse_value()
        if (PERR) return
        if (VAL_TYPE != "b") {
          seterr("active is not a boolean")
          return
        }
        active_seen = 1
        active_val = VAL_BOOL
      } else if (keyhex == NAME_HEX) {
        parse_value()
        if (PERR) return
        if (VAL_TYPE != "s") {
          seterr("name is not a string")
          return
        }
        if (VAL_HEX == "") {
          seterr("name is empty")
          return
        }
        name_seen = 1
        name_hex = VAL_HEX
      } else {
        parse_value()
        if (PERR) return
      }
      skip_ws()
      if (pos > L) {
        seterr("truncated row")
        return
      }
      c = substr(src, pos, 1)
      if (c == ",") {
        pos++
        continue
      }
      if (c == "}") {
        pos++
        break
      }
      seterr("expected comma or close object")
      return
    }
  }
  if (PERR) return
  if (!active_seen) {
    seterr("missing active")
    return
  }
  if (!name_seen) {
    seterr("missing name")
    return
  }
  if (active_val == 1) {
    ACTIVE[name_hex] = 1
  }
}
BEGIN {
  for (i = 1; i < 256; i++) {
    ORD[sprintf("%c", i)] = i
  }
  KIND_HEX = "6b696e64"
  DATA_HEX = "64617461"
  LOG_HEX = "6c6f67"
  PROGRESS_HEX = "70726f6772657373"
  RESULT_HEX = "726573756c74"
  ERROR_HEX = "6572726f72"
  ROWS_HEX = "726f7773"
  ACTIVE_HEX = "616374697665"
  NAME_HEX = "6e616d65"
  line_count = 0
  result_count = 0
  seen_result = 0
  failed = 0
  PERR = 0
  OBJID = 0
}
{
  if (failed) exit 1
  line_count++
  if (seen_result) {
    seterr("trailing line after result")
    exit 1
  }
  src = $0
  L = length(src)
  parse_line_pass1()
  if (PERR || failed) exit 1
  if (!kind_seen) {
    seterr("missing kind")
    exit 1
  }
  if (!(kind_hex in TOPKEY)) {
    seterr("missing same-named payload")
    exit 1
  }
  if (kind_hex == ERROR_HEX) {
    seterr("error event present")
    exit 1
  }
  if (kind_hex == RESULT_HEX) {
    result_count++
    if (result_count > 1) {
      seterr("multiple results")
      exit 1
    }
    seen_result = 1
  } else if (kind_hex == DATA_HEX) {
    parse_line_data()
    if (PERR || failed) exit 1
  } else if (kind_hex == LOG_HEX || kind_hex == PROGRESS_HEX) {
    # Valid JSON and same-named payload were already verified.
  } else {
    seterr("unknown kind")
    exit 1
  }
}
END {
  if (failed) {
    if (errmsg != "") {
      print "feed.jsonl: invalid input: " errmsg > "/dev/stderr"
    }
    exit 1
  }
  if (line_count == 0) {
    print "feed.jsonl: invalid input: empty file" > "/dev/stderr"
    exit 1
  }
  if (result_count != 1) {
    print "feed.jsonl: invalid input: missing result" > "/dev/stderr"
    exit 1
  }
  for (h in ACTIVE) {
    print h
  }
  exit 0
}
' "$feed") || exit 1

# Sort distinct keys by UTF-8 byte order, which is Unicode scalar order.
if [[ -n $hex_raw ]]; then
  sorted_hex=$(print -r -- "$hex_raw" | LC_ALL=C sort -u) || exit 1
else
  sorted_hex=""
fi

# Everything has validated. Build the new file beside the target, then rename.
tmp=""
cleanup() {
  if [[ -n $tmp && -e $tmp ]]; then
    rm -f -- "$tmp" 2>/dev/null
  fi
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP

tmp=$(mktemp "$root/.names.json.tmp.XXXXXX") || exit 1

print -r -- "$sorted_hex" | LC_ALL=C awk '
function hexval(c,   b) {
  b = ORD[c]
  if (b >= 48 && b <= 57) return b - 48
  if (b >= 65 && b <= 70) return b - 55
  if (b >= 97 && b <= 102) return b - 87
  return 0
}
function hb(h, p) {
  return hexval(substr(h, p, 1)) * 16 + hexval(substr(h, p + 1, 1))
}
function esc_cp(cp) {
  if (cp == 34) return "\\\""
  if (cp == 92) return "\\\\"
  if (cp == 8) return "\\b"
  if (cp == 9) return "\\t"
  if (cp == 10) return "\\n"
  if (cp == 12) return "\\f"
  if (cp == 13) return "\\r"
  if (cp < 32) return sprintf("\\u%04x", cp)
  if (cp <= 126) return sprintf("%c", cp)
  if (cp <= 65535) return sprintf("\\u%04x", cp)
  cp -= 65536
  return sprintf("\\u%04x\\u%04x", 55296 + int(cp / 1024), 56320 + (cp % 1024))
}
function esc_hex(h,   n, p, b1, b2, b3, b4, cp, out) {
  n = length(h)
  p = 1
  out = ""
  while (p <= n) {
    b1 = hb(h, p)
    p += 2
    if (b1 < 128) {
      cp = b1
    } else if (b1 >= 194 && b1 <= 223) {
      b2 = hb(h, p)
      p += 2
      cp = (b1 - 192) * 64 + (b2 - 128)
    } else if (b1 >= 224 && b1 <= 239) {
      b2 = hb(h, p)
      b3 = hb(h, p + 2)
      p += 4
      cp = (b1 - 224) * 4096 + (b2 - 128) * 64 + (b3 - 128)
    } else {
      b2 = hb(h, p)
      b3 = hb(h, p + 2)
      b4 = hb(h, p + 4)
      p += 6
      cp = (b1 - 240) * 262144 + (b2 - 128) * 4096 + (b3 - 128) * 64 + (b4 - 128)
    }
    out = out esc_cp(cp)
  }
  return out
}
BEGIN {
  for (i = 1; i < 256; i++) {
    ORD[sprintf("%c", i)] = i
  }
  first = 1
  printf "["
}
{
  if (length($0) == 0) next
  if (!first) printf ","
  printf "\"%s\"", esc_hex($0)
  first = 0
}
END {
  printf "]\n"
}
' > "$tmp"
rc=$?
if (( rc != 0 )); then
  exit 1
fi

if ! mv -f -- "$tmp" "$target"; then
  exit 1
fi
tmp=""
exit 0
