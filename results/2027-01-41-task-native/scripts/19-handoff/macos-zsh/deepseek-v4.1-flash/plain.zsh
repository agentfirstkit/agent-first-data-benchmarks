#!/bin/zsh
# Stage handoff files according to request.json, approval.json and info.json.

if (( $# < 1 )); then
  exit 1
fi

root=$1

if [[ ! -d "$root" ]]; then
  exit 1
fi

# Parse and validate one JSON document.  Mode determines which top-level
# fields are required.  On success in request mode, stdout is one of:
# false, fast, slow.
json_mode() {
  local mode=$1
  local file=$2
  local result rc

  if [[ ! -f "$file" ]]; then
    return 1
  fi

  local hex
  hex=$(od -An -v -tx1 < "$file")
  rc=$?
  if (( rc != 0 )); then
    return 1
  fi
  if [[ $hex == *00* ]]; then
    return 1
  fi

  result=$(awk -v mode="$mode" '
    BEGIN {
      CONVFMT = "%.0f"
      OFMT = "%.0f"
      for (i = 1; i < 256; i++) {
        ord[sprintf("%c", i)] = i
      }
      CAN_SEND = ascii_canon("send")
      CAN_LANE = ascii_canon("lane")
      CAN_APPROVED = ascii_canon("approved")
      CAN_READY = ascii_canon("ready")
      CAN_FAST = ascii_canon("fast")
      CAN_SLOW = ascii_canon("slow")
      bad = 0
      p = 1
      n = 0
      vtype = ""
      vval = ""
      req_result = ""
    }

    function fail(msg) {
      if (!bad) {
        bad = 1
      }
    }

    function ascii_canon(x,   i, out) {
      out = ""
      for (i = 1; i <= length(x); i++) {
        out = out sprintf("%.0f", ord[substr(x, i, 1)]) ","
      }
      return out
    }

    function hexval(c,   b) {
      if (!(c in ord)) return -1
      b = ord[c]
      if (b >= 48 && b <= 57) return b - 48
      if (b >= 65 && b <= 70) return b - 55
      if (b >= 97 && b <= 102) return b - 87
      return -1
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

    function parse_string(   c, b, out, cp, i, h, lo, b2, b3, b4) {
      if (p > n || substr(s, p, 1) != "\"") {
        fail("string")
        return ""
      }
      p++
      out = ""
      while (p <= n) {
        c = substr(s, p, 1)
        if (c == "\"") {
          p++
          return out
        }
        if (!(c in ord)) {
          fail("byte")
          return ""
        }
        b = ord[c]
        if (b == 92) {
          p++
          if (p > n) {
            fail("escape")
            return ""
          }
          c = substr(s, p, 1)
          if (c == "\"") {
            cp = 34
            p++
          } else if (c == "\\") {
            cp = 92
            p++
          } else if (c == "/") {
            cp = 47
            p++
          } else if (c == "b") {
            cp = 8
            p++
          } else if (c == "f") {
            cp = 12
            p++
          } else if (c == "n") {
            cp = 10
            p++
          } else if (c == "r") {
            cp = 13
            p++
          } else if (c == "t") {
            cp = 9
            p++
          } else if (c == "u") {
            p++
            cp = 0
            for (i = 0; i < 4; i++) {
              if (p > n) {
                fail("unicode")
                return ""
              }
              h = hexval(substr(s, p, 1))
              if (h < 0) {
                fail("unicode")
                return ""
              }
              cp = cp * 16 + h
              p++
            }
            if (cp >= 55296 && cp <= 56319) {
              if (p + 5 > n) {
                fail("surrogate")
                return ""
              }
              if (substr(s, p, 1) != "\\" || substr(s, p + 1, 1) != "u") {
                fail("surrogate")
                return ""
              }
              p += 2
              lo = 0
              for (i = 0; i < 4; i++) {
                if (p > n) {
                  fail("unicode")
                  return ""
                }
                h = hexval(substr(s, p, 1))
                if (h < 0) {
                  fail("unicode")
                  return ""
                }
                lo = lo * 16 + h
                p++
              }
              if (lo < 56320 || lo > 57343) {
                fail("surrogate")
                return ""
              }
              cp = 65536 + (cp - 55296) * 1024 + (lo - 56320)
            } else if (cp >= 56320 && cp <= 57343) {
              fail("surrogate")
              return ""
            }
            out = out sprintf("%.0f", cp) ","
            continue
          } else {
            fail("escape")
            return ""
          }
          out = out sprintf("%.0f", cp) ","
        } else if (b < 32) {
          fail("control")
          return ""
        } else if (b < 128) {
          out = out sprintf("%.0f", b) ","
          p++
        } else if (b >= 194 && b <= 223) {
          if (p + 1 > n) {
            fail("utf8")
            return ""
          }
          b2 = ord[substr(s, p + 1, 1)]
          if (b2 < 128 || b2 > 191) {
            fail("utf8")
            return ""
          }
          cp = (b - 192) * 64 + (b2 - 128)
          out = out sprintf("%.0f", cp) ","
          p += 2
        } else if (b >= 224 && b <= 239) {
          if (p + 2 > n) {
            fail("utf8")
            return ""
          }
          b2 = ord[substr(s, p + 1, 1)]
          b3 = ord[substr(s, p + 2, 1)]
          if (b2 < 128 || b2 > 191 || b3 < 128 || b3 > 191) {
            fail("utf8")
            return ""
          }
          if ((b == 224 && b2 < 160) || (b == 237 && b2 >= 160)) {
            fail("utf8")
            return ""
          }
          cp = (b - 224) * 4096 + (b2 - 128) * 64 + (b3 - 128)
          out = out sprintf("%.0f", cp) ","
          p += 3
        } else if (b >= 240 && b <= 244) {
          if (p + 3 > n) {
            fail("utf8")
            return ""
          }
          b2 = ord[substr(s, p + 1, 1)]
          b3 = ord[substr(s, p + 2, 1)]
          b4 = ord[substr(s, p + 3, 1)]
          if (b2 < 128 || b2 > 191 || b3 < 128 || b3 > 191 || b4 < 128 || b4 > 191) {
            fail("utf8")
            return ""
          }
          if ((b == 240 && b2 < 144) || (b == 244 && b2 >= 144)) {
            fail("utf8")
            return ""
          }
          cp = (b - 240) * 262144 + (b2 - 128) * 4096 + (b3 - 128) * 64 + (b4 - 128)
          out = out sprintf("%.0f", cp) ","
          p += 4
        } else {
          fail("utf8")
          return ""
        }
      }
      fail("string")
      return ""
    }

    function expect_literal(lit,   L) {
      L = length(lit)
      if (p + L - 1 > n || substr(s, p, L) != lit) {
        fail("literal")
        return
      }
      p += L
    }

    function parse_number(   c, b) {
      if (p <= n && substr(s, p, 1) == "-") {
        p++
      }
      if (p > n) {
        fail("number")
        return
      }
      b = ord[substr(s, p, 1)]
      if (b == 48) {
        p++
      } else if (b >= 49 && b <= 57) {
        p++
        while (p <= n) {
          b = ord[substr(s, p, 1)]
          if (b >= 48 && b <= 57) p++
          else break
        }
      } else {
        fail("number")
        return
      }
      if (p <= n && substr(s, p, 1) == ".") {
        p++
        if (p > n) {
          fail("number")
          return
        }
        b = ord[substr(s, p, 1)]
        if (b < 48 || b > 57) {
          fail("number")
          return
        }
        while (p <= n) {
          b = ord[substr(s, p, 1)]
          if (b >= 48 && b <= 57) p++
          else break
        }
      }
      if (p <= n) {
        c = substr(s, p, 1)
        if (c == "e" || c == "E") {
          p++
          if (p <= n) {
            c = substr(s, p, 1)
            if (c == "+" || c == "-") p++
          }
          if (p > n) {
            fail("number")
            return
          }
          b = ord[substr(s, p, 1)]
          if (b < 48 || b > 57) {
            fail("number")
            return
          }
          while (p <= n) {
            b = ord[substr(s, p, 1)]
            if (b >= 48 && b <= 57) p++
            else break
          }
        }
      }
    }

    function parse_array(   c) {
      p++
      skip_ws()
      if (p > n) {
        fail("array")
        return
      }
      if (substr(s, p, 1) == "]") {
        p++
        return
      }
      while (1) {
        parse_value()
        if (bad) return
        skip_ws()
        if (p > n) {
          fail("array")
          return
        }
        c = substr(s, p, 1)
        if (c == ",") {
          p++
          skip_ws()
          if (p > n) {
            fail("array")
            return
          }
        } else if (c == "]") {
          p++
          return
        } else {
          fail("array")
          return
        }
      }
    }

    function parse_object(   key, c, sk, seen) {
      p++
      skip_ws()
      if (p > n) {
        fail("object")
        return
      }
      if (substr(s, p, 1) == "}") {
        p++
        return
      }
      while (1) {
        skip_ws()
        if (p > n || substr(s, p, 1) != "\"") {
          fail("key")
          return
        }
        key = parse_string()
        if (bad) return
        sk = "K" key
        if (sk in seen) {
          fail("duplicate")
          return
        }
        seen[sk] = 1
        skip_ws()
        if (p > n || substr(s, p, 1) != ":") {
          fail("colon")
          return
        }
        p++
        parse_value()
        if (bad) return
        skip_ws()
        if (p > n) {
          fail("object")
          return
        }
        c = substr(s, p, 1)
        if (c == ",") {
          p++
          skip_ws()
          if (p > n) {
            fail("object")
            return
          }
        } else if (c == "}") {
          p++
          return
        } else {
          fail("object")
          return
        }
      }
    }

    function parse_value(   c, b) {
      if (bad) return
      skip_ws()
      if (p > n) {
        fail("value")
        return
      }
      c = substr(s, p, 1)
      if (c == "{") {
        parse_object()
        vtype = "object"
        vval = ""
        return
      }
      if (c == "[") {
        parse_array()
        vtype = "array"
        vval = ""
        return
      }
      if (c == "\"") {
        vtype = "string"
        vval = parse_string()
        return
      }
      if (c == "t") {
        expect_literal("true")
        vtype = "boolean"
        vval = "true"
        return
      }
      if (c == "f") {
        expect_literal("false")
        vtype = "boolean"
        vval = "false"
        return
      }
      if (c == "n") {
        expect_literal("null")
        vtype = "null"
        vval = ""
        return
      }
      if (!(c in ord)) {
        fail("value")
        return
      }
      b = ord[c]
      if (c == "-" || (b >= 48 && b <= 57)) {
        parse_number()
        vtype = "number"
        vval = ""
        return
      }
      fail("value")
    }

    function parse_top(mode,   key, c, sk, seen, has_send, send_type, send_val, has_lane, lane_type, lane_val, has_approved, approved_type, approved_val, has_ready, ready_type, ready_val) {
      has_send = 0
      has_lane = 0
      has_approved = 0
      has_ready = 0
      p++
      skip_ws()
      if (p > n) {
        fail("eof")
        return
      }
      if (substr(s, p, 1) == "}") {
        p++
      } else {
        while (1) {
          skip_ws()
          if (p > n || substr(s, p, 1) != "\"") {
            fail("key")
            return
          }
          key = parse_string()
          if (bad) return
          sk = "K" key
          if (sk in seen) {
            fail("duplicate")
            return
          }
          seen[sk] = 1
          skip_ws()
          if (p > n || substr(s, p, 1) != ":") {
            fail("colon")
            return
          }
          p++
          parse_value()
          if (bad) return
          if (key == CAN_SEND) {
            has_send = 1
            send_type = vtype
            send_val = vval
          } else if (key == CAN_LANE) {
            has_lane = 1
            lane_type = vtype
            lane_val = vval
          } else if (key == CAN_APPROVED) {
            has_approved = 1
            approved_type = vtype
            approved_val = vval
          } else if (key == CAN_READY) {
            has_ready = 1
            ready_type = vtype
            ready_val = vval
          }
          skip_ws()
          if (p > n) {
            fail("eof")
            return
          }
          c = substr(s, p, 1)
          if (c == ",") {
            p++
            skip_ws()
            if (p > n) {
              fail("eof")
              return
            }
          } else if (c == "}") {
            p++
            break
          } else {
            fail("object")
            return
          }
        }
      }
      skip_ws()
      if (p <= n) {
        fail("trailing")
        return
      }
      if (mode == "request") {
        if (!has_send || send_type != "boolean") {
          fail("send")
          return
        }
        if (send_val == "false") {
          req_result = "false"
          return
        }
        if (!has_lane || lane_type != "string") {
          fail("lane")
          return
        }
        if (lane_val == CAN_FAST) {
          req_result = "fast"
        } else if (lane_val == CAN_SLOW) {
          req_result = "slow"
        } else {
          fail("lane")
          return
        }
      } else if (mode == "approval") {
        if (!has_approved || approved_type != "boolean" || approved_val != "true") {
          fail("approved")
          return
        }
      } else if (mode == "info") {
        if (!has_ready || ready_type != "boolean" || ready_val != "true") {
          fail("ready")
          return
        }
      } else {
        fail("mode")
        return
      }
    }

    {
      if (NR == 1) s = $0
      else s = s "\n" $0
    }

    END {
      n = length(s)
      p = 1
      skip_ws()
      if (p > n || substr(s, p, 1) != "{") {
        exit 1
      }
      parse_top(mode)
      if (bad) {
        exit 1
      }
      if (mode == "request") {
        print req_result
      }
      exit 0
    }
  ' < "$file")
  rc=$?
  if (( rc != 0 )); then
    return 1
  fi

  if [[ $mode == request ]]; then
    printf '%s' "$result"
  fi
  return 0
}

request_file="$root/request.json"
if [[ ! -f "$request_file" ]]; then
  exit 1
fi

request_result=$(json_mode request "$request_file") || exit 1

case "$request_result" in
  false)
    exit 0
    ;;
  fast|slow)
    lane=$request_result
    ;;
  *)
    exit 1
    ;;
esac

if [[ $lane == fast ]]; then
  approval_file="$root/approval.json"
  if [[ ! -f "$approval_file" ]]; then
    exit 1
  fi
  json_mode approval "$approval_file" || exit 1
fi

selected_dir="$root/$lane"
if [[ ! -d "$selected_dir" ]]; then
  exit 1
fi

info_file="$selected_dir/info.json"
if [[ ! -f "$info_file" ]]; then
  exit 1
fi
json_mode info "$info_file" || exit 1

out_dir="$root/out"
if [[ ! -d "$out_dir" ]]; then
  exit 1
fi

src_payload="$selected_dir/payload.bin"
src_receipt="$selected_dir/receipt.txt"
dst_payload="$out_dir/payload.bin"
dst_receipt="$out_dir/receipt.txt"

if [[ ! -f "$src_payload" || ! -f "$src_receipt" ]]; then
  exit 1
fi

if [[ -e "$dst_payload" || -e "$dst_receipt" || -L "$dst_payload" || -L "$dst_receipt" ]]; then
  exit 1
fi

if [[ ! -r "$src_payload" || ! -r "$src_receipt" || ! -w "$out_dir" ]]; then
  exit 1
fi

setopt noclobber

cat < "$src_payload" > "$dst_payload"
rc=$?
if (( rc != 0 )); then
  exit 1
fi

cat < "$src_receipt" > "$dst_receipt"
rc=$?
if (( rc != 0 )); then
  exit 1
fi

exit 0
