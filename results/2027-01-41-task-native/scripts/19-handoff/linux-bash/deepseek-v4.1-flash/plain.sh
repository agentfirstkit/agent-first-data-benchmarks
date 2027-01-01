set -u

fail() {
  exit 1
}

json_check() {
  local mode="$1"
  local file="$2"
  awk -v mode="$mode" '
    function bail() {
      exit 1
    }

    function hexval(ch,    i) {
      i = index("0123456789", ch)
      if (i > 0) return i - 1
      i = index("abcdef", ch)
      if (i > 0) return i - 1 + 10
      i = index("ABCDEF", ch)
      if (i > 0) return i - 1 + 10
      return -1
    }

    function skip_ws(    c) {
      while (P <= N) {
        c = substr(S, P, 1)
        if (c == " " || c == "\t" || c == "\n" || c == "\r") {
          P++
        } else {
          break
        }
      }
    }

    function parse_string(    c, esc, code, h, i, ch) {
      if (substr(S, P, 1) != "\"") bail()
      P++
      V_STR = ""
      while (P <= N) {
        c = substr(S, P, 1)
        if (c == "\"") {
          P++
          V_TYPE = "string"
          return
        }
        if (c == "\\") {
          P++
          if (P > N) bail()
          esc = substr(S, P, 1)
          if (esc == "\"") {
            V_STR = V_STR "\""
            P++
          } else if (esc == "\\") {
            V_STR = V_STR "\\"
            P++
          } else if (esc == "/") {
            V_STR = V_STR "/"
            P++
          } else if (esc == "b" || esc == "f" || esc == "n" || esc == "r" || esc == "t") {
            V_STR = V_STR "\001"
            P++
          } else if (esc == "u") {
            P++
            if (P + 3 > N) bail()
            code = 0
            for (i = 0; i < 4; i++) {
              ch = substr(S, P + i, 1)
              h = hexval(ch)
              if (h < 0) bail()
              code = code * 16 + h
            }
            P += 4
            if (code >= 32 && code <= 126) {
              V_STR = V_STR sprintf("%c", code)
            } else {
              V_STR = V_STR "\001"
            }
          } else {
            bail()
          }
        } else {
          if (c ~ /[\000-\037]/) bail()
          V_STR = V_STR c
          P++
        }
      }
      bail()
    }

    function parse_literal(lit,    len) {
      len = length(lit)
      if (substr(S, P, len) != lit) bail()
      P += len
    }

    function parse_number(    start, c) {
      start = P
      c = substr(S, P, 1)
      if (c == "-") {
        P++
        if (P > N) bail()
        c = substr(S, P, 1)
      }
      if (c == "0") {
        P++
      } else if (index("123456789", c) > 0) {
        P++
        while (P <= N && index("0123456789", substr(S, P, 1)) > 0) P++
      } else {
        bail()
      }
      if (P <= N && substr(S, P, 1) == ".") {
        P++
        if (P > N || index("0123456789", substr(S, P, 1)) == 0) bail()
        while (P <= N && index("0123456789", substr(S, P, 1)) > 0) P++
      }
      if (P <= N) {
        c = substr(S, P, 1)
        if (c == "e" || c == "E") {
          P++
          if (P <= N) {
            c = substr(S, P, 1)
            if (c == "+" || c == "-") P++
          }
          if (P > N || index("0123456789", substr(S, P, 1)) == 0) bail()
          while (P <= N && index("0123456789", substr(S, P, 1)) > 0) P++
        }
      }
      V_TYPE = "number"
      V_STR = substr(S, start, P - start)
    }

    function parse_array(    c) {
      P++
      V_TYPE = "array"
      V_STR = ""
      skip_ws()
      if (P <= N && substr(S, P, 1) == "]") {
        P++
        return
      }
      while (1) {
        parse_value()
        skip_ws()
        if (P > N) bail()
        c = substr(S, P, 1)
        if (c == ",") {
          P++
          continue
        }
        if (c == "]") {
          P++
          return
        }
        bail()
      }
    }

    function parse_object(is_top,    c, key) {
      P++
      V_TYPE = "object"
      V_STR = ""
      skip_ws()
      if (P <= N && substr(S, P, 1) == "}") {
        P++
        return
      }
      while (1) {
        skip_ws()
        if (P > N || substr(S, P, 1) != "\"") bail()
        parse_string()
        key = V_STR
        skip_ws()
        if (P > N || substr(S, P, 1) != ":") bail()
        P++
        parse_value()
        if (is_top) {
          if (key == "send") {
            hasSend = 1
            sendType = V_TYPE
            sendVal = V_STR
          } else if (key == "lane") {
            hasLane = 1
            laneType = V_TYPE
            laneVal = V_STR
          } else if (key == "approved") {
            hasApproved = 1
            approvedType = V_TYPE
            approvedVal = V_STR
          } else if (key == "ready") {
            hasReady = 1
            readyType = V_TYPE
            readyVal = V_STR
          }
        }
        skip_ws()
        if (P > N) bail()
        c = substr(S, P, 1)
        if (c == ",") {
          P++
          continue
        }
        if (c == "}") {
          P++
          return
        }
        bail()
      }
    }

    function parse_value(    c) {
      skip_ws()
      if (P > N) bail()
      c = substr(S, P, 1)
      if (c == "{") {
        parse_object(0)
        return
      }
      if (c == "[") {
        parse_array()
        return
      }
      if (c == "\"") {
        parse_string()
        return
      }
      if (c == "t") {
        parse_literal("true")
        V_TYPE = "boolean"
        V_STR = "true"
        return
      }
      if (c == "f") {
        parse_literal("false")
        V_TYPE = "boolean"
        V_STR = "false"
        return
      }
      if (c == "n") {
        parse_literal("null")
        V_TYPE = "null"
        V_STR = ""
        return
      }
      if (c == "-" || index("0123456789", c) > 0) {
        parse_number()
        return
      }
      bail()
    }

    {
      S = S $0 "\n"
    }

    END {
      P = 1
      N = length(S)
      skip_ws()
      if (P > N || substr(S, P, 1) != "{") bail()
      parse_object(1)
      skip_ws()
      if (P <= N) bail()

      if (mode == "request") {
        if (!hasSend || sendType != "boolean") bail()
        if (sendVal == "false") {
          print "false"
          exit 0
        }
        if (sendVal != "true") bail()
        if (!hasLane || laneType != "string") bail()
        if (laneVal == "fast") {
          print "fast"
          exit 0
        }
        if (laneVal == "slow") {
          print "slow"
          exit 0
        }
        bail()
      } else if (mode == "approval") {
        if (!hasApproved || approvedType != "boolean" || approvedVal != "true") bail()
        print "ok"
        exit 0
      } else if (mode == "info") {
        if (!hasReady || readyType != "boolean" || readyVal != "true") bail()
        print "ok"
        exit 0
      }
      bail()
    }
  ' < "$file"
}

if [ "$#" -lt 1 ]; then
  fail
fi

root="$1"
[[ -d "$root" ]] || fail

request="$root/request.json"
[[ -f "$request" ]] || fail

outcome=$(json_check request "$request") || fail
case "$outcome" in
  false)
    exit 0
    ;;
  fast|slow)
    ;;
  *)
    fail
    ;;
esac

if [[ "$outcome" == "fast" ]]; then
  approval="$root/approval.json"
  [[ -f "$approval" ]] || fail
  result=$(json_check approval "$approval") || fail
  [[ "$result" == "ok" ]] || fail
fi

srcdir="$root/$outcome"
[[ -d "$srcdir" ]] || fail

info="$srcdir/info.json"
[[ -f "$info" ]] || fail
result=$(json_check info "$info") || fail
[[ "$result" == "ok" ]] || fail

payload="$srcdir/payload.bin"
receipt="$srcdir/receipt.txt"
[[ -f "$payload" && -r "$payload" ]] || fail
[[ -f "$receipt" && -r "$receipt" ]] || fail

out="$root/out"
[[ -d "$out" && -w "$out" ]] || fail

dest_payload="$out/payload.bin"
dest_receipt="$out/receipt.txt"

if [[ -e "$dest_payload" || -L "$dest_payload" || -e "$dest_receipt" || -L "$dest_receipt" ]]; then
  fail
fi

if ! cp -- "$payload" "$dest_payload"; then
  rm -f -- "$dest_payload"
  fail
fi
if ! cp -- "$receipt" "$dest_receipt"; then
  rm -f -- "$dest_payload" "$dest_receipt"
  fail
fi
exit 0
