set -o pipefail

if [ "$#" -lt 1 ]; then
  exit 1
fi
root=$1
if [ -z "$root" ]; then
  exit 1
fi
if [ -L "$root" ] || [ ! -d "$root" ]; then
  exit 1
fi
base=${root%/}
feed="${base}/feed.jsonl"
out="${base}/names.json"
if [ -L "$feed" ] || [ ! -f "$feed" ] || [ ! -r "$feed" ]; then
  exit 1
fi
if [ -L "$out" ]; then
  exit 1
fi
if [ -e "$out" ] && [ ! -f "$out" ]; then
  exit 1
fi

parse_feed() {
  LC_ALL=C awk -v emit="$1" '
  function fail() {
    failed = 1
    exit 1
  }

  function hex6(cp) {
    return HX[int(cp/1048576)%16] HX[int(cp/65536)%16] HX[int(cp/4096)%16] HX[int(cp/256)%16] HX[int(cp/16)%16] HX[int(cp)%16]
  }

  function akey(t,    i, r) {
    r = ""
    for (i = 1; i <= length(t); i++) {
      r = r hex6(ORD[substr(t, i, 1)])
    }
    return r
  }

  function skip_ws(    c, o) {
    while (p <= n) {
      c = substr(s, p, 1)
      o = ORD[c]
      if (o == 32 || o == 9 || o == 10 || o == 13) {
        p++
      } else {
        break
      }
    }
  }

  function read_hex4(    i, c, v) {
    v = 0
    for (i = 0; i < 4; i++) {
      if (p > n) fail()
      c = substr(s, p, 1)
      if (!(c in HV)) fail()
      v = v * 16 + HV[c]
      p++
    }
    return v
  }

  function json_escape(cp) {
    if (cp == 34) return "\\\""
    if (cp == 92) return "\\\\"
    if (cp == 8) return "\\b"
    if (cp == 12) return "\\f"
    if (cp == 10) return "\\n"
    if (cp == 13) return "\\r"
    if (cp == 9) return "\\t"
    if (cp < 32) return "\\u00" HX[int(cp/16)] HX[int(cp)%16]
    if (cp < 128) return CH[cp]
    if (cp < 2048) return CH[192+int(cp/64)] CH[128+int(cp)%64]
    if (cp < 65536) return CH[224+int(cp/4096)] CH[128+int(cp/64)%64] CH[128+int(cp)%64]
    return CH[240+int(cp/262144)] CH[128+int(cp/4096)%64] CH[128+int(cp/64)%64] CH[128+int(cp)%64]
  }

  function parse_string(want,    c, o, cp, hi, lo, esc, canon, json, b1, b2, b3) {
    if (p > n || substr(s, p, 1) != "\"") fail()
    p++
    canon = ""
    json = ""
    while (1) {
      if (p > n) fail()
      c = substr(s, p, 1)
      o = ORD[c]
      if (c == "\"") {
        p++
        break
      }
      if (o < 32) fail()
      if (c == "\\") {
        p++
        if (p > n) fail()
        esc = substr(s, p, 1)
        p++
        if (esc == "\"") cp = 34
        else if (esc == "\\") cp = 92
        else if (esc == "/") cp = 47
        else if (esc == "b") cp = 8
        else if (esc == "f") cp = 12
        else if (esc == "n") cp = 10
        else if (esc == "r") cp = 13
        else if (esc == "t") cp = 9
        else if (esc == "u") {
          hi = read_hex4()
          if (hi >= 55296 && hi <= 56319) {
            if (p + 1 > n || substr(s, p, 2) != "\\u") fail()
            p += 2
            lo = read_hex4()
            if (lo < 56320 || lo > 57343) fail()
            cp = 65536 + (hi - 55296) * 1024 + (lo - 56320)
          } else if (hi >= 56320 && hi <= 57343) {
            fail()
          } else {
            cp = hi
          }
        } else {
          fail()
        }
      } else if (o < 128) {
        cp = o
        p++
      } else if (o >= 194 && o <= 223) {
        if (p + 1 > n) fail()
        b1 = ORD[substr(s, p + 1, 1)]
        if (b1 < 128 || b1 > 191) fail()
        cp = (o - 192) * 64 + (b1 - 128)
        p += 2
      } else if (o >= 224 && o <= 239) {
        if (p + 2 > n) fail()
        b1 = ORD[substr(s, p + 1, 1)]
        b2 = ORD[substr(s, p + 2, 1)]
        if (b1 < 128 || b1 > 191 || b2 < 128 || b2 > 191) fail()
        if (o == 224 && b1 < 160) fail()
        if (o == 237 && b1 > 159) fail()
        cp = (o - 224) * 4096 + (b1 - 128) * 64 + (b2 - 128)
        p += 3
      } else if (o >= 240 && o <= 244) {
        if (p + 3 > n) fail()
        b1 = ORD[substr(s, p + 1, 1)]
        b2 = ORD[substr(s, p + 2, 1)]
        b3 = ORD[substr(s, p + 3, 1)]
        if (b1 < 128 || b1 > 191 || b2 < 128 || b2 > 191 || b3 < 128 || b3 > 191) fail()
        if (o == 240 && b1 < 144) fail()
        if (o == 244 && b1 > 143) fail()
        cp = (o - 240) * 262144 + (b1 - 128) * 4096 + (b2 - 128) * 64 + (b3 - 128)
        p += 4
      } else {
        fail()
      }
      if (want > 0) canon = canon hex6(cp)
      if (want == 2) json = json json_escape(cp)
    }
    str_json = json
    return canon
  }

  function parse_number(    c) {
    if (p <= n && substr(s, p, 1) == "-") p++
    if (p > n) fail()
    c = substr(s, p, 1)
    if (c == "0") {
      p++
    } else if (c >= "1" && c <= "9") {
      p++
      while (p <= n) {
        c = substr(s, p, 1)
        if (c < "0" || c > "9") break
        p++
      }
    } else {
      fail()
    }
    if (p <= n && substr(s, p, 1) == ".") {
      p++
      if (p > n) fail()
      c = substr(s, p, 1)
      if (c < "0" || c > "9") fail()
      while (p <= n) {
        c = substr(s, p, 1)
        if (c < "0" || c > "9") break
        p++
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
        if (p > n) fail()
        c = substr(s, p, 1)
        if (c < "0" || c > "9") fail()
        while (p <= n) {
          c = substr(s, p, 1)
          if (c < "0" || c > "9") break
          p++
        }
      }
    }
  }

  function parse_bool(    c) {
    c = substr(s, p, 1)
    if (c == "t") {
      if (p + 3 > n || substr(s, p, 4) != "true") fail()
      p += 4
      return 1
    }
    if (c == "f") {
      if (p + 4 > n || substr(s, p, 5) != "false") fail()
      p += 5
      return 0
    }
    fail()
  }

  function parse_value(    c) {
    skip_ws()
    if (p > n) fail()
    c = substr(s, p, 1)
    if (c == "{") {
      parse_generic_object()
    } else if (c == "[") {
      parse_generic_array()
    } else if (c == "\"") {
      parse_string(0)
    } else if (c == "t") {
      if (p + 3 > n || substr(s, p, 4) != "true") fail()
      p += 4
    } else if (c == "f") {
      if (p + 4 > n || substr(s, p, 5) != "false") fail()
      p += 5
    } else if (c == "n") {
      if (p + 3 > n || substr(s, p, 4) != "null") fail()
      p += 4
    } else if (c == "-" || (c >= "0" && c <= "9")) {
      parse_number()
    } else {
      fail()
    }
  }

  function parse_generic_object(    id, key, dk, sep) {
    p++
    skip_ws()
    if (p <= n && substr(s, p, 1) == "}") {
      p++
      return
    }
    id = ++OID
    while (1) {
      skip_ws()
      if (p > n || substr(s, p, 1) != "\"") fail()
      key = parse_string(1)
      dk = id SUBSEP key
      if (dk in seen) fail()
      seen[dk] = 1
      skip_ws()
      if (p > n || substr(s, p, 1) != ":") fail()
      p++
      skip_ws()
      parse_value()
      skip_ws()
      if (p > n) fail()
      sep = substr(s, p, 1)
      if (sep == ",") {
        p++
        continue
      }
      if (sep == "}") {
        p++
        return
      }
      fail()
    }
  }

  function parse_generic_array(    sep) {
    p++
    skip_ws()
    if (p <= n && substr(s, p, 1) == "]") {
      p++
      return
    }
    while (1) {
      skip_ws()
      parse_value()
      skip_ws()
      if (p > n) fail()
      sep = substr(s, p, 1)
      if (sep == ",") {
        p++
        continue
      }
      if (sep == "]") {
        p++
        return
      }
      fail()
    }
  }

  function parse_row(    id, key, dk, sep, seen_active, seen_name, active, namecanon, namejson) {
    skip_ws()
    if (p > n || substr(s, p, 1) != "{") fail()
    p++
    id = ++OID
    seen_active = 0
    seen_name = 0
    active = 0
    namecanon = ""
    namejson = ""
    skip_ws()
    if (p <= n && substr(s, p, 1) == "}") fail()
    while (1) {
      skip_ws()
      if (p > n || substr(s, p, 1) != "\"") fail()
      key = parse_string(1)
      dk = id SUBSEP key
      if (dk in seen) fail()
      seen[dk] = 1
      skip_ws()
      if (p > n || substr(s, p, 1) != ":") fail()
      p++
      skip_ws()
      if (key == K_ACTIVE) {
        active = parse_bool()
        seen_active = 1
      } else if (key == K_NAME) {
        namecanon = parse_string(2)
        namejson = str_json
        if (length(namecanon) == 0) fail()
        seen_name = 1
      } else {
        parse_value()
      }
      skip_ws()
      if (p > n) fail()
      sep = substr(s, p, 1)
      if (sep == ",") {
        p++
        continue
      }
      if (sep == "}") {
        p++
        break
      }
      fail()
    }
    if (!seen_active || !seen_name) fail()
    if (active && emit == 1) names[namecanon] = namejson
  }

  function parse_rows(    sep) {
    skip_ws()
    if (p > n || substr(s, p, 1) != "[") fail()
    p++
    skip_ws()
    if (p <= n && substr(s, p, 1) == "]") {
      p++
      return
    }
    while (1) {
      skip_ws()
      parse_row()
      skip_ws()
      if (p > n) fail()
      sep = substr(s, p, 1)
      if (sep == ",") {
        p++
        continue
      }
      if (sep == "]") {
        p++
        return
      }
      fail()
    }
  }

  function parse_data(    id, key, dk, sep, seen_rows) {
    skip_ws()
    if (p > n || substr(s, p, 1) != "{") fail()
    p++
    id = ++OID
    seen_rows = 0
    skip_ws()
    if (p <= n && substr(s, p, 1) == "}") fail()
    while (1) {
      skip_ws()
      if (p > n || substr(s, p, 1) != "\"") fail()
      key = parse_string(1)
      dk = id SUBSEP key
      if (dk in seen) fail()
      seen[dk] = 1
      skip_ws()
      if (p > n || substr(s, p, 1) != ":") fail()
      p++
      skip_ws()
      if (key == K_ROWS) {
        parse_rows()
        seen_rows = 1
      } else {
        parse_value()
      }
      skip_ws()
      if (p > n) fail()
      sep = substr(s, p, 1)
      if (sep == ",") {
        p++
        continue
      }
      if (sep == "}") {
        p++
        break
      }
      fail()
    }
    if (!seen_rows) fail()
  }

  function parse_line(line,    id, key, dk, sep, kindcanon, seen_kind, seen_data, seen_log, seen_progress, seen_result, seen_error, fieldcount) {
    s = line
    n = length(s)
    p = 1
    id = ++OID
    seen_kind = 0
    seen_data = 0
    seen_log = 0
    seen_progress = 0
    seen_result = 0
    seen_error = 0
    fieldcount = 0
    kindcanon = ""
    skip_ws()
    if (p > n || substr(s, p, 1) != "{") fail()
    p++
    skip_ws()
    if (p <= n && substr(s, p, 1) == "}") {
      p++
    } else {
      while (1) {
        skip_ws()
        if (p > n || substr(s, p, 1) != "\"") fail()
        key = parse_string(1)
        dk = id SUBSEP key
        if (dk in seen) fail()
        seen[dk] = 1
        fieldcount++
        skip_ws()
        if (p > n || substr(s, p, 1) != ":") fail()
        p++
        skip_ws()
        if (key == K_KIND) {
          kindcanon = parse_string(1)
          seen_kind = 1
        } else if (key == K_DATA) {
          parse_data()
          seen_data = 1
        } else if (key == K_LOG) {
          parse_value()
          seen_log = 1
        } else if (key == K_PROGRESS) {
          parse_value()
          seen_progress = 1
        } else if (key == K_RESULT) {
          parse_value()
          seen_result = 1
        } else if (key == K_ERROR) {
          parse_value()
          seen_error = 1
        } else {
          parse_value()
        }
        skip_ws()
        if (p > n) fail()
        sep = substr(s, p, 1)
        if (sep == ",") {
          p++
          continue
        }
        if (sep == "}") {
          p++
          break
        }
        fail()
      }
    }
    skip_ws()
    if (p <= n) fail()
    if (!seen_kind) fail()
    if (kindcanon == K_DATA) {
      if (!seen_data || fieldcount != 2) fail()
    } else if (kindcanon == K_LOG) {
      if (!seen_log || fieldcount != 2) fail()
    } else if (kindcanon == K_PROGRESS) {
      if (!seen_progress || fieldcount != 2) fail()
    } else if (kindcanon == K_RESULT) {
      if (!seen_result || fieldcount != 2) fail()
      if (result_seen) fail()
      result_seen = 1
      result_count++
    } else if (kindcanon == K_ERROR) {
      fail()
    } else {
      fail()
    }
  }

  BEGIN {
    failed = 0
    result_seen = 0
    result_count = 0
    OID = 0
    emit = emit + 0
    HX[0] = "0"; HX[1] = "1"; HX[2] = "2"; HX[3] = "3"
    HX[4] = "4"; HX[5] = "5"; HX[6] = "6"; HX[7] = "7"
    HX[8] = "8"; HX[9] = "9"; HX[10] = "a"; HX[11] = "b"
    HX[12] = "c"; HX[13] = "d"; HX[14] = "e"; HX[15] = "f"
    HV["0"] = 0; HV["1"] = 1; HV["2"] = 2; HV["3"] = 3
    HV["4"] = 4; HV["5"] = 5; HV["6"] = 6; HV["7"] = 7
    HV["8"] = 8; HV["9"] = 9; HV["a"] = 10; HV["b"] = 11
    HV["c"] = 12; HV["d"] = 13; HV["e"] = 14; HV["f"] = 15
    HV["A"] = 10; HV["B"] = 11; HV["C"] = 12; HV["D"] = 13
    HV["E"] = 14; HV["F"] = 15
    for (i = 0; i < 256; i++) {
      CH[i] = sprintf("%c", i)
      ORD[CH[i]] = i
    }
    K_KIND = akey("kind")
    K_DATA = akey("data")
    K_LOG = akey("log")
    K_PROGRESS = akey("progress")
    K_RESULT = akey("result")
    K_ERROR = akey("error")
    K_ROWS = akey("rows")
    K_ACTIVE = akey("active")
    K_NAME = akey("name")
  }

  {
    if (failed) exit 1
    if (result_seen) fail()
    parse_line($0)
  }

  END {
    if (failed) exit 1
    if (NR == 0) exit 1
    if (result_count != 1) exit 1
    if (emit == 1) {
      for (k in names) {
        print k "\t" names[k]
      }
    }
  }
  ' "$2"
}

parse_feed 0 "$feed"
status=$?
if [ "$status" -ne 0 ]; then
  exit 1
fi

tmp=$(mktemp "${base}/.names.json.XXXXXX")
status=$?
if [ "$status" -ne 0 ] || [ -z "$tmp" ]; then
  exit 1
fi
trap 'rm -f -- "$tmp"' EXIT

parse_feed 1 "$feed" | LC_ALL=C sort | LC_ALL=C awk '
  BEGIN {
    first = 1
    bad = 0
    printf "["
  }
  {
    t = index($0, "\t")
    if (t == 0) {
      bad = 1
      exit 1
    }
    v = substr($0, t + 1)
    if (!first) printf ","
    printf "\"%s\"", v
    first = 0
  }
  END {
    if (bad) exit 1
    printf "]\n"
  }
' > "$tmp"
status=$?
if [ "$status" -ne 0 ]; then
  rm -f -- "$tmp"
  trap - EXIT
  exit 1
fi

mv -f -- "$tmp" "$out"
status=$?
if [ "$status" -ne 0 ]; then
  rm -f -- "$tmp"
  trap - EXIT
  exit 1
fi
trap - EXIT
exit 0
