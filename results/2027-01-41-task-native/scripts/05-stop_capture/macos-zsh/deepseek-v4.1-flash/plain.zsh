#!/bin/zsh -f

export LC_ALL=C

if (( $# != 1 )); then
  exit 2
fi

root=$1
if [[ -z $root || ! -d $root || ! -r $root || ! -x $root ]]; then
  exit 2
fi

if [[ $root == "/" ]]; then
  file="/recording.yaml"
elif [[ $root == /* ]]; then
  file="${root%/}/recording.yaml"
else
  file="./${root%/}/recording.yaml"
fi

if [[ ! -f $file || -L $file || ! -r $file ]]; then
  exit 2
fi

IFS= read -r -d '' raw < "$file"
read_rc=$?
if (( read_rc == 0 )); then
  exit 2
fi
if (( read_rc != 1 )); then
  exit 2
fi
if [[ -z $raw ]]; then
  exit 2
fi

if [[ ${raw[-1]} == $'\n' ]]; then
  final_nl=1
else
  final_nl=0
fi

out=$(LC_ALL=C awk -v final_nl="$final_nl" '
BEGIN {
  for (bi = 1; bi < 256; bi++) {
    ORD[sprintf("%c", bi)] = bi
  }
  SQ = sprintf("%c", 39)
  DQ = sprintf("%c", 34)
  err = 0
  M = 0
  content_seen = 0
  doc_start_seen = 0
  doc_end_seen = 0
  audio_seen = 0
  root_audio_mapping = 0
  capture_seen = 0
  target_ok = 0
  target_line = 0
  target_vstart = 0
  target_vend = 0
  target_repl = ""
  map_count = 0
  pos = 0
  H_OK = 0
  H_VAL = 0
  P_END = 0
}

{
  L[NR] = $0
}

function hexval(ch) {
  if (ch >= "0" && ch <= "9") return ORD[ch] - 48
  if (ch >= "a" && ch <= "f") return ORD[ch] - 87
  if (ch >= "A" && ch <= "F") return ORD[ch] - 55
  return -1
}

function parse_hex(s, start, cnt, limit,   i, ch, d, v) {
  if (start + cnt - 1 > limit) {
    H_OK = 0
    return 0
  }
  v = 0
  for (i = 0; i < cnt; i++) {
    ch = substr(s, start + i, 1)
    d = hexval(ch)
    if (d < 0) {
      H_OK = 0
      return 0
    }
    v = v * 16 + d
  }
  H_OK = 1
  return v
}

function utf8(cp,   b1, b2, b3, b4) {
  if (cp < 0 || cp > 1114111 || (cp >= 55296 && cp <= 57343)) {
    err = 1
    return ""
  }
  if (cp <= 127) {
    return sprintf("%c", cp)
  }
  if (cp <= 2047) {
    b1 = 192 + int(cp / 64)
    b2 = 128 + (cp % 64)
    return sprintf("%c%c", b1, b2)
  }
  if (cp <= 65535) {
    b1 = 224 + int(cp / 4096)
    b2 = 128 + int((cp % 4096) / 64)
    b3 = 128 + (cp % 64)
    return sprintf("%c%c%c", b1, b2, b3)
  }
  b1 = 240 + int(cp / 262144)
  b2 = 128 + int((cp % 262144) / 4096)
  b3 = 128 + int((cp % 4096) / 64)
  b4 = 128 + (cp % 64)
  return sprintf("%c%c%c%c", b1, b2, b3, b4)
}

function parse_double(s, start, limit,   j, ch, cp, res) {
  res = ""
  j = start + 1
  while (j <= limit) {
    ch = substr(s, j, 1)
    if (ch == DQ) {
      P_END = j + 1
      return res
    }
    if (ch == "\\") {
      j++
      if (j > limit) {
        err = 1
        return ""
      }
      ch = substr(s, j, 1)
      if (ch == "0") {
        res = res utf8(0); j++
      } else if (ch == "a") {
        res = res utf8(7); j++
      } else if (ch == "b") {
        res = res utf8(8); j++
      } else if (ch == "t") {
        res = res utf8(9); j++
      } else if (ch == "n") {
        res = res utf8(10); j++
      } else if (ch == "v") {
        res = res utf8(11); j++
      } else if (ch == "f") {
        res = res utf8(12); j++
      } else if (ch == "r") {
        res = res utf8(13); j++
      } else if (ch == "e") {
        res = res utf8(27); j++
      } else if (ch == " ") {
        res = res utf8(32); j++
      } else if (ch == DQ) {
        res = res utf8(34); j++
      } else if (ch == "/") {
        res = res utf8(47); j++
      } else if (ch == "\\") {
        res = res utf8(92); j++
      } else if (ch == "N") {
        res = res utf8(133); j++
      } else if (ch == "_") {
        res = res utf8(160); j++
      } else if (ch == "L") {
        res = res utf8(8232); j++
      } else if (ch == "P") {
        res = res utf8(8233); j++
      } else if (ch == "x") {
        cp = parse_hex(s, j + 1, 2, limit)
        if (!H_OK) { err = 1; return "" }
        res = res utf8(cp)
        j += 3
      } else if (ch == "u") {
        cp = parse_hex(s, j + 1, 4, limit)
        if (!H_OK) { err = 1; return "" }
        res = res utf8(cp)
        j += 5
      } else if (ch == "U") {
        cp = parse_hex(s, j + 1, 8, limit)
        if (!H_OK) { err = 1; return "" }
        res = res utf8(cp)
        j += 9
      } else {
        err = 1
        return ""
      }
      if (err) return ""
    } else {
      res = res ch
      j++
    }
  }
  err = 1
  return ""
}

function parse_single(s, start, limit,   j, ch, res) {
  res = ""
  j = start + 1
  while (j <= limit) {
    ch = substr(s, j, 1)
    if (ch == SQ) {
      if (j + 1 <= limit && substr(s, j + 1, 1) == SQ) {
        res = res SQ
        j += 2
      } else {
        P_END = j + 1
        return res
      }
    } else {
      res = res ch
      j++
    }
  }
  err = 1
  return ""
}

function validate_bytes(s, n,   j, b, b2, b3, b4, cp) {
  j = 1
  while (j <= n) {
    b = ORD[substr(s, j, 1)]
    if (b == "") { err = 1; return }
    if (b < 128) {
      if (b == 9) {
        j++
      } else if (b == 13) {
        err = 1
        return
      } else if (b < 32 || b == 127) {
        err = 1
        return
      } else {
        j++
      }
    } else if (b >= 194 && b <= 223) {
      if (j + 1 > n) { err = 1; return }
      b2 = ORD[substr(s, j + 1, 1)]
      if (b2 < 128 || b2 > 191) { err = 1; return }
      cp = (b - 192) * 64 + (b2 - 128)
      if (cp < 160 && cp != 133) { err = 1; return }
      j += 2
    } else if (b == 224) {
      if (j + 2 > n) { err = 1; return }
      b2 = ORD[substr(s, j + 1, 1)]
      b3 = ORD[substr(s, j + 2, 1)]
      if (b2 < 160 || b2 > 191 || b3 < 128 || b3 > 191) { err = 1; return }
      j += 3
    } else if ((b >= 225 && b <= 236) || (b >= 238 && b <= 239)) {
      if (j + 2 > n) { err = 1; return }
      b2 = ORD[substr(s, j + 1, 1)]
      b3 = ORD[substr(s, j + 2, 1)]
      if (b2 < 128 || b2 > 191 || b3 < 128 || b3 > 191) { err = 1; return }
      cp = (b - 224) * 4096 + (b2 - 128) * 64 + (b3 - 128)
      if (cp == 65534 || cp == 65535) { err = 1; return }
      j += 3
    } else if (b == 237) {
      if (j + 2 > n) { err = 1; return }
      b2 = ORD[substr(s, j + 1, 1)]
      b3 = ORD[substr(s, j + 2, 1)]
      if (b2 < 128 || b2 > 159 || b3 < 128 || b3 > 191) { err = 1; return }
      cp = (b - 224) * 4096 + (b2 - 128) * 64 + (b3 - 128)
      if (cp == 65534 || cp == 65535) { err = 1; return }
      j += 3
    } else if (b == 240) {
      if (j + 3 > n) { err = 1; return }
      b2 = ORD[substr(s, j + 1, 1)]
      b3 = ORD[substr(s, j + 2, 1)]
      b4 = ORD[substr(s, j + 3, 1)]
      if (b2 < 144 || b2 > 191 || b3 < 128 || b3 > 191 || b4 < 128 || b4 > 191) { err = 1; return }
      j += 4
    } else if (b >= 241 && b <= 243) {
      if (j + 3 > n) { err = 1; return }
      b2 = ORD[substr(s, j + 1, 1)]
      b3 = ORD[substr(s, j + 2, 1)]
      b4 = ORD[substr(s, j + 3, 1)]
      if (b2 < 128 || b2 > 191 || b3 < 128 || b3 > 191 || b4 < 128 || b4 > 191) { err = 1; return }
      j += 4
    } else if (b == 244) {
      if (j + 3 > n) { err = 1; return }
      b2 = ORD[substr(s, j + 1, 1)]
      b3 = ORD[substr(s, j + 2, 1)]
      b4 = ORD[substr(s, j + 3, 1)]
      if (b2 < 128 || b2 > 143 || b3 < 128 || b3 > 191 || b4 < 128 || b4 > 191) { err = 1; return }
      j += 4
    } else {
      err = 1
      return
    }
  }
}

function bad_plain_start(s, q, limit,   c, nxt) {
  c = substr(s, q, 1)
  if (c == "#" || c == "&" || c == "*" || c == "!" || c == "|" || c == ">" || c == "%" || c == "@" || c == "`" || c == "[" || c == "]" || c == "{" || c == "}" || c == ",") {
    return 1
  }
  if (c == "-" || c == "?" || c == ":") {
    if (q + 1 > limit) return 1
    nxt = substr(s, q + 1, 1)
    if (nxt == " " || nxt == "\t") return 1
  }
  return 0
}

function parse_anchor(s, start, limit,   j, ch, n) {
  j = start + 1
  n = 0
  while (j <= limit) {
    ch = substr(s, j, 1)
    if (ch == " " || ch == "\t" || ch == "," || ch == "[" || ch == "]" || ch == "{" || ch == "}") break
    j++
    n++
  }
  if (n == 0) {
    err = 1
    return start
  }
  return j
}

function marker_tail_ok(after,   n, k, ch) {
  n = length(after)
  if (n == 0) return 1
  ch = substr(after, 1, 1)
  if (ch != " " && ch != "\t") return 0
  k = 1
  while (k <= n) {
    ch = substr(after, k, 1)
    if (ch == " " || ch == "\t") {
      k++
    } else {
      break
    }
  }
  if (k > n) return 1
  if (substr(after, k, 1) == "#") return 1
  return 0
}

function parse_entry(lineno, s, plen, p, indent,   len, q, ch, key, j, colon, ke, prev, vs, c, vstart, vend, val, kind, comment_at, after, sp, had_ws, k, nxt, tok, hasval) {
  len = plen
  q = p
  if (substr(s, q, 1) == "&") {
    j = parse_anchor(s, q, len)
    if (err) return
    if (j > len || (substr(s, j, 1) != " " && substr(s, j, 1) != "\t")) {
      err = 1
      return
    }
    while (j <= len && (substr(s, j, 1) == " " || substr(s, j, 1) == "\t")) j++
    if (j > len) {
      err = 1
      return
    }
    q = j
  }
  ch = substr(s, q, 1)
  key = ""
  colon = 0
  if (ch == DQ || ch == SQ) {
    if (ch == DQ) {
      key = parse_double(s, q, len)
    } else {
      key = parse_single(s, q, len)
    }
    if (err) return
    q = P_END
    while (q <= len && (substr(s, q, 1) == " " || substr(s, q, 1) == "\t")) q++
    if (q > len || substr(s, q, 1) != ":") {
      err = 1
      return
    }
    if (q < len && substr(s, q + 1, 1) != " " && substr(s, q + 1, 1) != "\t") {
      err = 1
      return
    }
    colon = q
  } else {
    if (bad_plain_start(s, q, len)) {
      err = 1
      return
    }
    j = q
    while (j <= len) {
      ch = substr(s, j, 1)
      if (ch == "#" && j > q) {
        prev = substr(s, j - 1, 1)
        if (prev == " " || prev == "\t") {
          err = 1
          return
        }
      }
      if (ch == ":") {
        if (j == len || substr(s, j + 1, 1) == " " || substr(s, j + 1, 1) == "\t") {
          colon = j
          break
        }
      }
      j++
    }
    if (colon == 0) {
      err = 1
      return
    }
    ke = colon - 1
    while (ke >= q && (substr(s, ke, 1) == " " || substr(s, ke, 1) == "\t")) ke--
    if (ke < q) {
      err = 1
      return
    }
    if (substr(s, ke, 1) == ":") {
      err = 1
      return
    }
    key = substr(s, q, ke - q + 1)
  }
  hasval = 0
  kind = ""
  vstart = 0
  vend = 0
  val = ""

  vs = colon + 1
  while (vs <= len && (substr(s, vs, 1) == " " || substr(s, vs, 1) == "\t")) vs++
  if (vs <= len && substr(s, vs, 1) == "&") {
    j = parse_anchor(s, vs, len)
    if (err) return
    if (j <= len && substr(s, j, 1) != " " && substr(s, j, 1) != "\t") {
      err = 1
      return
    }
    while (j <= len && (substr(s, j, 1) == " " || substr(s, j, 1) == "\t")) j++
    vs = j
  }
  if (vs <= len && substr(s, vs, 1) != "#") {
    c = substr(s, vs, 1)
    if (c == DQ || c == SQ) {
      if (c == DQ) {
        val = parse_double(s, vs, len)
      } else {
        val = parse_single(s, vs, len)
      }
      if (err) return
      after = P_END
      sp = after
      while (sp <= len && (substr(s, sp, 1) == " " || substr(s, sp, 1) == "\t")) sp++
      had_ws = (sp > after)
      if (sp <= len) {
        if (substr(s, sp, 1) == "#") {
          if (!had_ws) {
            err = 1
            return
          }
        } else {
          err = 1
          return
        }
      }
      hasval = 1
      kind = "quoted"
      vstart = vs
      vend = P_END - 1
    } else {
      if (bad_plain_start(s, vs, len)) {
        err = 1
        return
      }
      comment_at = 0
      j = vs
      while (j <= len) {
        ch = substr(s, j, 1)
        if (ch == "#" && j > vs) {
          prev = substr(s, j - 1, 1)
          if (prev == " " || prev == "\t") {
            comment_at = j
            break
          }
        }
        j++
      }
      if (comment_at > 0) {
        vend = comment_at - 1
      } else {
        vend = len
      }
      while (vend >= vs && (substr(s, vend, 1) == " " || substr(s, vend, 1) == "\t")) vend--
      if (vend >= vs) {
        tok = substr(s, vs, vend - vs + 1)
        k = vs
        while (k <= vend) {
          ch = substr(s, k, 1)
          if (ch == ":") {
            if (k == vend) {
              err = 1
              return
            }
            nxt = substr(s, k + 1, 1)
            if (nxt == " " || nxt == "\t") {
              err = 1
              return
            }
          }
          k++
        }
        hasval = 1
        kind = "plain"
        val = tok
        vstart = vs
        vend = vend
      }
    }
  }

  M++
  E_line[M] = lineno
  E_indent[M] = indent
  E_key[M] = key
  E_hasval[M] = hasval
  E_kind[M] = kind
  E_val[M] = val
  E_vstart[M] = vstart
  E_vend[M] = vend
}

function parse_line(i,   orig, len, plen, st, p, indent, tab_seen, ch, rest, after) {
  orig = L[i]
  len = length(orig)
  plen = len
  if (len > 0 && substr(orig, len, 1) == "\r") {
    if (!(i == NR && final_nl == 0)) {
      plen = len - 1
    }
  }
  validate_bytes(orig, plen)
  if (err) return

  st = 1
  if (i == 1 && plen >= 3 && ORD[substr(orig, 1, 1)] == 239 && ORD[substr(orig, 2, 1)] == 187 && ORD[substr(orig, 3, 1)] == 191) {
    st = 4
  }

  p = st
  indent = 0
  tab_seen = 0
  while (p <= plen) {
    ch = substr(orig, p, 1)
    if (ch == " ") {
      if (!tab_seen) indent++
      p++
    } else if (ch == "\t") {
      tab_seen = 1
      p++
    } else {
      break
    }
  }
  if (p > plen) return
  if (substr(orig, p, 1) == "#") return
  if (tab_seen) {
    err = 1
    return
  }

  rest = substr(orig, p, plen - p + 1)
  if (indent == 0 && length(rest) >= 3) {
    ch = substr(rest, 1, 3)
    if (ch == "---" || ch == "...") {
      after = substr(rest, 4)
      if (after == "" || substr(after, 1, 1) == " " || substr(after, 1, 1) == "\t") {
        if (!marker_tail_ok(after)) {
          err = 1
          return
        }
        if (ch == "---") {
          if (content_seen || doc_start_seen || doc_end_seen) {
            err = 1
            return
          }
          doc_start_seen = 1
        } else {
          if (doc_end_seen || !content_seen) {
            err = 1
            return
          }
          doc_end_seen = 1
        }
        return
      }
    }
  }

  if (doc_end_seen) {
    err = 1
    return
  }
  content_seen = 1
  parse_entry(i, orig, plen, p, indent)
}

function parse_mapping(ind, ctx,   mapid, n, key, sk, has_child, child_ind, child_ctx, val) {
  mapid = ++map_count
  while (pos <= M) {
    n = pos
    if (E_indent[n] < ind) break
    if (E_indent[n] > ind) {
      err = 1
      return
    }
    key = E_key[n]
    sk = mapid SUBSEP key
    if (sk in seen) {
      err = 1
      return
    }
    seen[sk] = 1
    pos++

    has_child = 0
    if (!E_hasval[n] && pos <= M && E_indent[pos] > ind) {
      has_child = 1
      child_ind = E_indent[pos]
    }

    child_ctx = "other"
    if (ctx == "root") {
      if (key == "audio") {
        audio_seen = 1
        if (has_child) {
          root_audio_mapping = 1
          child_ctx = "audio"
        } else {
          root_audio_mapping = 0
        }
      }
    } else if (ctx == "audio") {
      if (key == "capture") {
        capture_seen = 1
        if (has_child) {
          target_ok = 0
        } else if (!E_hasval[n]) {
          target_ok = 0
        } else if (E_kind[n] != "plain") {
          target_ok = 0
        } else {
          val = E_val[n]
          if (val == "true" || val == "True" || val == "TRUE") {
            target_ok = 1
            target_line = E_line[n]
            target_vstart = E_vstart[n]
            target_vend = E_vend[n]
            if (val == "true") {
              target_repl = "false"
            } else if (val == "True") {
              target_repl = "False"
            } else {
              target_repl = "FALSE"
            }
          } else {
            target_ok = 0
          }
        }
      }
    }

    if (has_child) {
      parse_mapping(child_ind, child_ctx)
      if (err) return
    }
  }
}

END {
  if (err) exit 1
  for (li = 1; li <= NR; li++) {
    parse_line(li)
    if (err) exit 1
  }
  if (M < 1) exit 1
  pos = 1
  parse_mapping(E_indent[1], "root")
  if (err) exit 1
  if (pos <= M) exit 1
  if (!audio_seen || !root_audio_mapping) exit 1
  if (!capture_seen || !target_ok) exit 1

  orig = L[target_line]
  L[target_line] = substr(orig, 1, target_vstart - 1) target_repl substr(orig, target_vend + 1)
  for (li = 1; li <= NR; li++) {
    printf "%s", L[li]
    if (li < NR || final_nl == 1) printf "\n"
  }
  printf "\001"
}
' "$file")
awk_rc=$?
if (( awk_rc != 0 )); then
  exit 2
fi

if [[ -z $out || ${out[-1]} != $'\001' ]]; then
  exit 2
fi
out=${out%$'\001'}

if ! print -rn -- "$out" > "$file"; then
  exit 2
fi
exit 0
