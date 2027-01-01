set -u
tmp=
cleanup() {
  if [ -n "$tmp" ]; then
    rm -f -- "$tmp" || true
  fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

if [ "$#" -lt 1 ]; then
  exit 1
fi
root=$1
if [ -z "$root" ] || [ ! -d "$root" ]; then
  exit 1
fi
gate="$root/gate.jsonl"
groups="$root/groups.json"
route="$root/route.json"

if [ -L "$gate" ] || [ ! -f "$gate" ] || [ ! -r "$gate" ]; then
  exit 1
fi
if [ -L "$groups" ] || [ ! -f "$groups" ] || [ ! -r "$groups" ]; then
  exit 1
fi
if [ -L "$route" ]; then
  exit 1
fi
if [ -e "$route" ] && [ ! -f "$route" ]; then
  exit 1
fi

if ! route_content=$(GATE_FILE="$gate" GROUPS_FILE="$groups" LC_ALL=C awk '
BEGIN {
  for (i = 1; i < 256; i++) ord[sprintf("%c", i)] = i
  K_KIND = ahex("kind")
  K_RESULT = ahex("result")
  K_READY = ahex("ready")
  K_LOG = ahex("log")
  K_PROGRESS = ahex("progress")
  K_MEMBERS = ahex("members")
  K_ENABLED = ahex("enabled")
  K_PRIMARY = ahex("primary")
  K_NAME = ahex("name")
  HEX_RESULT = ahex("result")
  HEX_LOG = ahex("log")
  HEX_PROGRESS = ahex("progress")

  gatefile = ENVIRON["GATE_FILE"]
  groupsfile = ENVIRON["GROUPS_FILE"]
  if (gatefile == "" || groupsfile == "") bad("missing file path")

  next_id = 0
  seen_result = 0
  line_no = 0
  while (1) {
    r = (getline line < gatefile)
    if (r < 0) bad("cannot read gate file")
    if (r == 0) break
    line_no++
    if (seen_result) bad("trailing gate record")
    root_node = parse_doc(line)
    check_gate(root_node)
  }
  close(gatefile)
  if (!seen_result) bad("missing result record")

  raw = ""
  first = 1
  while (1) {
    r = (getline line < groupsfile)
    if (r < 0) bad("cannot read groups file")
    if (r == 0) break
    if (first) {
      raw = line
      first = 0
    } else {
      raw = raw "\n" line
    }
  }
  close(groupsfile)

  root_node = parse_doc(raw)
  check_groups(root_node)
  qcount = 0
  for (h in qual) qcount++
  if (qcount != 2) bad("need exactly two distinct names")

  h1 = ""
  h2 = ""
  for (h in qual) {
    if (h1 == "") {
      h1 = h
    } else {
      if (h < h1) {
        h2 = h1
        h1 = h
      } else {
        h2 = h
      }
    }
  }
  printf "[%s,%s]\n", json_string(h1), json_string(h2)
}

function ahex(s,   i, b, r) {
  r = ""
  for (i = 1; i <= length(s); i++) {
    b = ord[substr(s, i, 1)]
    r = r sprintf("%02x", b)
  }
  return r
}

function bad(msg) {
  exit 1
}

function new_node(t) {
  next_id++
  ntype[next_id] = t
  return next_id
}

function nibble(c) {
  if (c >= "0" && c <= "9") return ord[c] - 48
  if (c >= "a" && c <= "f") return ord[c] - 87
  if (c >= "A" && c <= "F") return ord[c] - 55
  return -1
}

function hex_byte(s) {
  return nibble(substr(s, 1, 1)) * 16 + nibble(substr(s, 2, 1))
}

function parse_hex4(   i, c, v, d) {
  v = 0
  for (i = 0; i < 4; i++) {
    if (pos > slen) bad("short unicode escape")
    c = substr(src, pos, 1)
    d = nibble(c)
    if (d < 0) bad("bad unicode escape")
    v = v * 16 + d
    pos++
  }
  return v
}

function utf8hex(cp) {
  if (cp <= 127) return sprintf("%02x", cp)
  if (cp <= 2047) {
    return sprintf("%02x%02x", 192 + int(cp / 64), 128 + (cp % 64))
  }
  if (cp <= 65535) {
    return sprintf("%02x%02x%02x", 224 + int(cp / 4096), 128 + int((cp % 4096) / 64), 128 + (cp % 64))
  }
  return sprintf("%02x%02x%02x%02x", 240 + int(cp / 262144), 128 + int((cp % 262144) / 4096), 128 + int((cp % 4096) / 64), 128 + (cp % 64))
}

function byte_at(p,   c) {
  if (p > slen || p < 1) return -1
  c = substr(src, p, 1)
  if (!(c in ord)) return -1
  return ord[c]
}

function parse_string(   out, ch, b1, b2, b3, b4, esc, code, lo) {
  pos++
  out = ""
  while (pos <= slen) {
    ch = substr(src, pos, 1)
    if (ch == "\"") {
      pos++
      return out
    }
    if (ch == "\\") {
      pos++
      if (pos > slen) bad("unfinished escape")
      esc = substr(src, pos, 1)
      pos++
      if (esc == "\"") out = out "22"
      else if (esc == "\\") out = out "5c"
      else if (esc == "/") out = out "2f"
      else if (esc == "b") out = out "08"
      else if (esc == "f") out = out "0c"
      else if (esc == "n") out = out "0a"
      else if (esc == "r") out = out "0d"
      else if (esc == "t") out = out "09"
      else if (esc == "u") {
        code = parse_hex4()
        if (code >= 55296 && code <= 56319) {
          if (pos + 1 > slen || substr(src, pos, 2) != "\\u") bad("missing low surrogate")
          pos += 2
          lo = parse_hex4()
          if (lo < 56320 || lo > 57343) bad("bad low surrogate")
          code = 65536 + (code - 55296) * 1024 + (lo - 56320)
        } else if (code >= 56320 && code <= 57343) {
          bad("lone low surrogate")
        }
        out = out utf8hex(code)
      } else {
        bad("bad escape")
      }
      continue
    }
    b1 = ord[ch]
    if (b1 == "") bad("invalid byte")
    if (b1 < 32) bad("unescaped control")
    if (b1 < 128) {
      out = out sprintf("%02x", b1)
      pos++
    } else if (b1 >= 194 && b1 <= 223) {
      b2 = byte_at(pos + 1)
      if (b2 < 128 || b2 > 191) bad("invalid utf8")
      out = out sprintf("%02x%02x", b1, b2)
      pos += 2
    } else if (b1 >= 224 && b1 <= 239) {
      b2 = byte_at(pos + 1)
      b3 = byte_at(pos + 2)
      if (b3 < 128 || b3 > 191) bad("invalid utf8")
      if (b1 == 224) {
        if (b2 < 160 || b2 > 191) bad("invalid utf8")
      } else if (b1 == 237) {
        if (b2 < 128 || b2 > 159) bad("invalid utf8")
      } else {
        if (b2 < 128 || b2 > 191) bad("invalid utf8")
      }
      out = out sprintf("%02x%02x%02x", b1, b2, b3)
      pos += 3
    } else if (b1 >= 240 && b1 <= 244) {
      b2 = byte_at(pos + 1)
      b3 = byte_at(pos + 2)
      b4 = byte_at(pos + 3)
      if (b3 < 128 || b3 > 191 || b4 < 128 || b4 > 191) bad("invalid utf8")
      if (b1 == 240) {
        if (b2 < 144 || b2 > 191) bad("invalid utf8")
      } else if (b1 == 244) {
        if (b2 < 128 || b2 > 143) bad("invalid utf8")
      } else {
        if (b2 < 128 || b2 > 191) bad("invalid utf8")
      }
      out = out sprintf("%02x%02x%02x%02x", b1, b2, b3, b4)
      pos += 4
    } else {
      bad("invalid utf8")
    }
  }
  bad("unterminated string")
}

function skip_ws(   c) {
  while (pos <= slen) {
    c = substr(src, pos, 1)
    if (c == " " || c == "\t" || c == "\n" || c == "\r") pos++
    else break
  }
}

function parse_number(   start, c, id) {
  start = pos
  if (substr(src, pos, 1) == "-") pos++
  if (pos > slen) bad("bad number")
  c = substr(src, pos, 1)
  if (c == "0") {
    pos++
  } else if (c >= "1" && c <= "9") {
    pos++
    while (pos <= slen) {
      c = substr(src, pos, 1)
      if (c >= "0" && c <= "9") pos++
      else break
    }
  } else {
    bad("bad number")
  }
  if (pos <= slen && substr(src, pos, 1) == ".") {
    pos++
    if (pos > slen) bad("bad number")
    c = substr(src, pos, 1)
    if (!(c >= "0" && c <= "9")) bad("bad number")
    pos++
    while (pos <= slen) {
      c = substr(src, pos, 1)
      if (c >= "0" && c <= "9") pos++
      else break
    }
  }
  if (pos <= slen && (substr(src, pos, 1) == "e" || substr(src, pos, 1) == "E")) {
    pos++
    if (pos <= slen && (substr(src, pos, 1) == "+" || substr(src, pos, 1) == "-")) pos++
    if (pos > slen) bad("bad number")
    c = substr(src, pos, 1)
    if (!(c >= "0" && c <= "9")) bad("bad number")
    pos++
    while (pos <= slen) {
      c = substr(src, pos, 1)
      if (c >= "0" && c <= "9") pos++
      else break
    }
  }
  id = new_node("n")
  return id
}

function parse_value(   c, id) {
  skip_ws()
  if (pos > slen) bad("unexpected end")
  c = substr(src, pos, 1)
  if (c == "{") return parse_object()
  if (c == "[") return parse_array()
  if (c == "\"") {
    id = new_node("s")
    nhex[id] = parse_string()
    return id
  }
  if (c == "t") {
    if (substr(src, pos, 4) != "true") bad("bad literal")
    pos += 4
    id = new_node("b")
    nbool[id] = 1
    return id
  }
  if (c == "f") {
    if (substr(src, pos, 5) != "false") bad("bad literal")
    pos += 5
    id = new_node("b")
    nbool[id] = 0
    return id
  }
  if (c == "n") {
    if (substr(src, pos, 4) != "null") bad("bad literal")
    pos += 4
    return new_node("z")
  }
  if (c == "-" || (c >= "0" && c <= "9")) return parse_number()
  bad("unexpected character")
}

function parse_object(   id, key, val, c, mk) {
  id = new_node("o")
  pos++
  skip_ws()
  if (pos > slen) bad("unterminated object")
  if (substr(src, pos, 1) == "}") {
    pos++
    return id
  }
  while (1) {
    skip_ws()
    if (pos > slen || substr(src, pos, 1) != "\"") bad("expected key")
    key = parse_string()
    mk = id SUBSEP key
    if (mk in oval) bad("duplicate key")
    skip_ws()
    if (pos > slen || substr(src, pos, 1) != ":") bad("expected colon")
    pos++
    val = parse_value()
    oval[mk] = val
    skip_ws()
    if (pos > slen) bad("unterminated object")
    c = substr(src, pos, 1)
    if (c == ",") {
      pos++
      continue
    }
    if (c == "}") {
      pos++
      return id
    }
    bad("expected comma or closing brace")
  }
}

function parse_array(   id, val, c, n) {
  id = new_node("a")
  n = 0
  pos++
  skip_ws()
  if (pos > slen) bad("unterminated array")
  if (substr(src, pos, 1) == "]") {
    pos++
    alen[id] = 0
    return id
  }
  while (1) {
    val = parse_value()
    n++
    aitem[id, n] = val
    skip_ws()
    if (pos > slen) bad("unterminated array")
    c = substr(src, pos, 1)
    if (c == ",") {
      pos++
      continue
    }
    if (c == "]") {
      pos++
      alen[id] = n
      return id
    }
    bad("expected comma or closing bracket")
  }
}

function parse_doc(text,   root) {
  src = text
  pos = 1
  slen = length(src)
  skip_ws()
  if (pos > slen) bad("empty json")
  root = parse_value()
  skip_ws()
  if (pos <= slen) bad("trailing json data")
  return root
}

function has_field(obj, keyhex) {
  return ((obj SUBSEP keyhex) in oval)
}

function field(obj, keyhex) {
  return oval[obj SUBSEP keyhex]
}

function check_gate(root,   kindnode, khex, pnode, ready) {
  if (ntype[root] != "o") bad("gate record is not object")
  if (!has_field(root, K_KIND)) bad("missing kind")
  kindnode = field(root, K_KIND)
  if (ntype[kindnode] != "s") bad("kind is not string")
  khex = nhex[kindnode]
  if (khex == HEX_RESULT) {
    if (!has_field(root, K_RESULT)) bad("missing result payload")
    pnode = field(root, K_RESULT)
    if (ntype[pnode] != "o") bad("result payload is not object")
    if (!has_field(pnode, K_READY)) bad("missing ready")
    ready = field(pnode, K_READY)
    if (ntype[ready] != "b" || nbool[ready] != 1) bad("ready is not true")
    seen_result = 1
  } else if (khex == HEX_LOG) {
    if (!has_field(root, K_LOG)) bad("missing log payload")
  } else if (khex == HEX_PROGRESS) {
    if (!has_field(root, K_PROGRESS)) bad("missing progress payload")
  } else {
    bad("disallowed gate kind")
  }
}

function check_groups(root,   gc, gi, g, mnode, mc, mj, mem, en, pr, nam, h) {
  if (ntype[root] != "a") bad("groups root is not array")
  gc = alen[root]
  for (gi = 1; gi <= gc; gi++) {
    g = aitem[root, gi]
    if (ntype[g] != "o") bad("group is not object")
    if (!has_field(g, K_MEMBERS)) bad("missing members")
    mnode = field(g, K_MEMBERS)
    if (ntype[mnode] != "a") bad("members is not array")
    mc = alen[mnode]
    for (mj = 1; mj <= mc; mj++) {
      mem = aitem[mnode, mj]
      if (ntype[mem] != "o") bad("member is not object")
      if (!has_field(mem, K_ENABLED)) bad("missing enabled")
      en = field(mem, K_ENABLED)
      if (ntype[en] != "b") bad("enabled is not boolean")
      if (nbool[en] == 1) {
        if (!has_field(mem, K_PRIMARY)) bad("missing primary")
        pr = field(mem, K_PRIMARY)
        if (ntype[pr] != "b") bad("primary is not boolean")
        if (!has_field(mem, K_NAME)) bad("missing name")
        nam = field(mem, K_NAME)
        if (ntype[nam] != "s") bad("name is not string")
        if (length(nhex[nam]) == 0) bad("empty name")
        if (nbool[pr] == 1) {
          h = nhex[nam]
          qual[h] = 1
        }
      }
    }
  }
}

function json_string(hex,   s, k, b) {
  s = "\""
  for (k = 1; k <= length(hex); k += 2) {
    b = hex_byte(substr(hex, k, 2))
    if (b == 34) s = s "\\\""
    else if (b == 92) s = s "\\\\"
    else if (b == 8) s = s "\\b"
    else if (b == 9) s = s "\\t"
    else if (b == 10) s = s "\\n"
    else if (b == 12) s = s "\\f"
    else if (b == 13) s = s "\\r"
    else if (b < 32) s = s sprintf("\\u%04x", b)
    else s = s sprintf("%c", b)
  }
  return s "\""
}
'); then
  exit 1
fi

if [ -z "$route_content" ]; then
  exit 1
fi

if ! tmp=$(mktemp -- "$root/.route.tmp.XXXXXX"); then
  tmp=
  exit 1
fi
if [ -z "$tmp" ]; then
  exit 1
fi
if ! printf '%s\n' "$route_content" > "$tmp"; then
  exit 1
fi
if ! chmod 644 -- "$tmp"; then
  exit 1
fi
if ! mv -f -- "$tmp" "$route"; then
  exit 1
fi
tmp=
exit 0
