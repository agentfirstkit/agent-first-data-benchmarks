#!/bin/zsh -f
# Usage: /bin/zsh -f solution.zsh ROOT [ARGS...]
# Reads project.name from every ROOT/src/**/pyproject.toml (hidden dirs included)
# and writes ROOT/names.json (JSON array, code point order, duplicates kept).
# Every input is validated before anything is written.

emulate -L zsh
setopt pipefail
export LC_ALL=C

die() {
  print -r -- "error: $*" >&2
  exit 1
}

(( $# >= 1 )) || die "usage: solution.zsh ROOT"
root=$1
case $root in
  -*) root=./$root ;;
esac
[[ -n $root ]] || die "empty ROOT"
[[ -d $root && ! -L $root ]] || die "ROOT is not a real directory"

src=$root/src
[[ -d $src && ! -L $src ]] || die "missing src directory"

links=$(find "$src" -type l -print -quit) || die "cannot scan src"
[[ -z $links ]] || die "symbolic link inside src"

out_file=$root/names.json
if [[ -e $out_file || -L $out_file ]]; then
  [[ -f $out_file && ! -L $out_file ]] || die "names.json exists and is not a regular file"
fi

AWK_PROG=$(cat <<'AWK_EOF'
function err(m) { print "error: " m " (byte " P ")" > "/dev/stderr"; exit 1 }
function enc(s) { return length(s) ":" s }
function skip_ws(   c) {
  while (P <= N) { c = substr(S, P, 1); if (c == " " || c == "\t") P++; else break }
}
function skip_comment(   c) {
  while (P <= N) {
    c = substr(S, P, 1)
    if (c == "\n") break
    if (c == "\r") { if (substr(S, P + 1, 1) != "\n") err("bare CR"); break }
    P++
  }
}
function skip_ws_nl(   c) {
  while (P <= N) {
    c = substr(S, P, 1)
    if (c == " " || c == "\t") P++
    else if (c == "#") skip_comment()
    else if (c == "\n") P++
    else if (c == "\r" && substr(S, P + 1, 1) == "\n") P += 2
    else break
  }
}
function eol(   c) {
  skip_ws()
  if (substr(S, P, 1) == "#") skip_comment()
  if (P > N) return
  c = substr(S, P, 1)
  if (c == "\n") P++
  else if (c == "\r" && substr(S, P + 1, 1) == "\n") P += 2
  else err("unexpected character")
}
function utf8hex(cp) {
  if (cp < 128) return sprintf("%02x", cp)
  if (cp < 2048) return sprintf("%02x%02x", 192 + int(cp / 64), 128 + cp % 64)
  if (cp < 65536) return sprintf("%02x%02x%02x", 224 + int(cp / 4096), 128 + int(cp / 64) % 64, 128 + cp % 64)
  return sprintf("%02x%02x%02x%02x", 240 + int(cp / 262144), 128 + int(cp / 4096) % 64, 128 + int(cp / 64) % 64, 128 + cp % 64)
}
# at a backslash in a basic string; returns hex of decoded bytes, advances P
function esc_at(   c, n, i, cp, v) {
  P++
  c = substr(S, P, 1)
  if (c == "b") { P++; return "08" }
  if (c == "t") { P++; return "09" }
  if (c == "n") { P++; return "0a" }
  if (c == "f") { P++; return "0c" }
  if (c == "r") { P++; return "0d" }
  if (c == "\"") { P++; return "22" }
  if (c == "\\") { P++; return "5c" }
  if (c == "u") n = 4
  else if (c == "U") n = 8
  else err("invalid escape")
  P++
  cp = 0
  for (i = 0; i < n; i++) {
    v = HV[tolower(substr(S, P, 1))]
    if (v == "") err("invalid unicode escape")
    cp = cp * 16 + v
    P++
  }
  if (cp > 1114111 || (cp >= 55296 && cp <= 57343)) err("invalid code point")
  return utf8hex(cp)
}
function basic_line(   out, c) {
  P++; out = ""
  while (1) {
    if (P > N) err("unterminated string")
    c = substr(S, P, 1)
    if (c == "\"") { P++; break }
    if (c == "\n" || c == "\r") err("newline in string")
    if (c == "\\") { out = out esc_at(); continue }
    out = out HEXOF[c]; P++
  }
  return out
}
function lit_line(   out, c) {
  P++; out = ""
  while (1) {
    if (P > N) err("unterminated literal string")
    c = substr(S, P, 1)
    if (c == "'") { P++; break }
    if (c == "\n" || c == "\r") err("newline in literal string")
    out = out HEXOF[c]; P++
  }
  return out
}
function ml_str(lit,   q, tri, q4, q5, out, c, c2, j) {
  q = lit ? "'" : "\""
  tri = q q q; q4 = tri q; q5 = q4 q
  P += 3
  if (substr(S, P, 1) == "\n") P++
  else if (substr(S, P, 2) == "\r\n") P += 2
  out = ""
  while (1) {
    if (P > N) err("unterminated multi-line string")
    if (substr(S, P, 3) == tri) {
      if (substr(S, P, 5) == q5) { P += 5; return out HEXOF[q] HEXOF[q] }
      if (substr(S, P, 4) == q4) { P += 4; return out HEXOF[q] }
      P += 3
      return out
    }
    c = substr(S, P, 1)
    if (c == "\\" && !lit) {
      j = P + 1
      while (substr(S, j, 1) == " " || substr(S, j, 1) == "\t") j++
      if (substr(S, j, 1) == "\n" || (substr(S, j, 1) == "\r" && substr(S, j + 1, 1) == "\n")) {
        P = j
        while (P <= N) {
          c2 = substr(S, P, 1)
          if (c2 == " " || c2 == "\t" || c2 == "\n") P++
          else if (c2 == "\r" && substr(S, P + 1, 1) == "\n") P += 2
          else break
        }
      } else {
        out = out esc_at()
      }
      continue
    }
    if (c == "\r") {
      if (substr(S, P + 1, 1) != "\n") err("bare CR")
      out = out "0d0a"; P += 2; continue
    }
    out = out HEXOF[c]; P++
  }
}
function bare_tok(   start, c, t) {
  start = P
  while (P <= N) {
    c = substr(S, P, 1)
    if (c ~ /[A-Za-z0-9_+.:-]/) P++
    else if (c == " " && substr(S, start, P - start) ~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]$/ && substr(S, P + 1, 1) ~ /[0-9]/) P++
    else break
  }
  return substr(S, start, P - start)
}
function classify(t) {
  if (t == "true" || t == "false") return "bool"
  if (t ~ /^[+-]?(inf|nan)$/) return "float"
  if (t ~ /^[+-]?(0|[1-9]([_]?[0-9])*)$/) return "int"
  if (t ~ /^0x[0-9a-fA-F]([_]?[0-9a-fA-F])*$/) return "int"
  if (t ~ /^0o[0-7]([_]?[0-7])*$/) return "int"
  if (t ~ /^0b[01]([_]?[01])*$/) return "int"
  if (t ~ /^[+-]?(0|[1-9]([_]?[0-9])*)(\.[0-9]([_]?[0-9])*)?([eE][+-]?[0-9]([_]?[0-9])*)?$/ && t ~ /[.eE]/) return "float"
  if (t ~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]([Tt ][0-9][0-9]:[0-9][0-9]:[0-9][0-9](\.[0-9]+)?([Zz]|[+-][0-9][0-9]:[0-9][0-9])?)?$/) return "datetime"
  if (t ~ /^[0-9][0-9]:[0-9][0-9]:[0-9][0-9](\.[0-9]+)?$/) return "datetime"
  return ""
}
function parse_key(out,   n, c, s, start) {
  n = 0
  while (1) {
    skip_ws()
    c = substr(S, P, 1)
    if (c == "\"") s = basic_line_key()
    else if (c == "'") s = lit_line_key()
    else {
      start = P
      while (P <= N && substr(S, P, 1) ~ /[A-Za-z0-9_-]/) P++
      s = substr(S, start, P - start)
      if (s == "") err("expected key")
      s = plain_hex(s)
    }
    out[++n] = s
    skip_ws()
    if (substr(S, P, 1) == ".") { P++; continue }
    break
  }
  return n
}
# quoted keys are returned as hex of decoded bytes, plain keys likewise
function plain_hex(s,   i, r) {
  r = ""
  for (i = 1; i <= length(s); i++) r = r HEXOF[substr(s, i, 1)]
  return r
}
function basic_line_key() { return basic_line() }
function lit_line_key() { return lit_line() }
function parse_array(   c) {
  P++
  while (1) {
    skip_ws_nl()
    if (P > N) err("unterminated array")
    c = substr(S, P, 1)
    if (c == "]") { P++; return "array" }
    CNT++
    parse_value("#" CNT)
    skip_ws_nl()
    c = substr(S, P, 1)
    if (c == ",") { P++; continue }
    if (c == "]") { P++; return "array" }
    err("expected , or ] in array")
  }
}
function parse_inline(full,   c) {
  P++
  skip_ws()
  if (substr(S, P, 1) == "}") { P++; return "inline" }
  while (1) {
    parse_keyval(full)
    skip_ws()
    c = substr(S, P, 1)
    if (c == ",") { P++; skip_ws(); continue }
    if (c == "}") { P++; return "inline" }
    err("expected , or } in inline table")
  }
}
function parse_value(full,   c, tok, t) {
  c = substr(S, P, 1)
  if (c == "\"" || c == "'") {
    if (substr(S, P, 3) == c c c) LASTSTR = ml_str(c == "'")
    else if (c == "'") LASTSTR = lit_line()
    else LASTSTR = basic_line()
    return "string"
  }
  if (c == "[") return parse_array()
  if (c == "{") return parse_inline(full)
  tok = bare_tok()
  if (tok == "") err("expected value")
  t = classify(tok)
  if (t == "") err("invalid value")
  return t
}
function parse_keyval(base,   kc, pc, m, j, acc, full, t) {
  m = parse_key(kc)
  acc = base
  for (j = 1; j <= m; j++) { acc = acc enc(kc[j]); pc[j] = acc }
  full = acc
  for (j = 1; j < m; j++) {
    if (pc[j] in REG) {
      if (REG[pc[j]] == "V" || REG[pc[j]] == "L" || REG[pc[j]] == "A" || REG[pc[j]] == "T") err("key path conflicts with a defined value or table")
    } else REG[pc[j]] = "D"
  }
  if (full in REG) err("duplicate key")
  skip_ws()
  if (substr(S, P, 1) != "=") err("expected =")
  P++
  skip_ws()
  t = parse_value(full)
  if (t == "inline") REG[full] = "L"
  else {
    REG[full] = "V"
    if (t == "string") { ISSTR[full] = 1; STR[full] = LASTSTR }
  }
}
function parse_header(   kc, pc, m, j, acc, full, dbl, k, dl, nd, i) {
  dbl = (substr(S, P + 1, 1) == "[")
  P += dbl ? 2 : 1
  m = parse_key(kc)
  acc = ""
  for (j = 1; j <= m; j++) { acc = acc enc(kc[j]); pc[j] = acc }
  full = acc
  skip_ws()
  if (dbl) {
    if (substr(S, P, 2) != "]]") err("expected ]]")
    P += 2
    if (full in REG) {
      if (REG[full] != "A") err("array of tables conflicts with a defined table or value")
      nd = 0
      for (k in REG) if (k != full && index(k, full) == 1) dl[++nd] = k
      for (i = 1; i <= nd; i++) delete REG[dl[i]]
    } else REG[full] = "A"
  } else {
    if (substr(S, P, 1) != "]") err("expected ]")
    P++
    if (full in REG) {
      if (REG[full] != "I") err("table defined twice")
    }
    REG[full] = "T"
  }
  for (j = 1; j < m; j++) {
    if (pc[j] in REG) {
      if (REG[pc[j]] == "V" || REG[pc[j]] == "L") err("table path conflicts with a value")
    } else REG[pc[j]] = "I"
  }
  BASE = full
  eol()
}
BEGIN {
  for (i = 1; i < 256; i++) {
    c = sprintf("%c", i)
    HEXOF[c] = sprintf("%02x", i)
    CHR[i] = c
  }
  hv = "0123456789abcdef"
  for (i = 0; i < 16; i++) HV[substr(hv, i + 1, 1)] = i
  HEXOF[""] = ""
  BASE = ""; CNT = 0
}
{ S = S $0 }
END {
  N = length(S); P = 1
  while (1) {
    skip_ws_nl()
    if (P > N) break
    if (substr(S, P, 1) == "[") parse_header()
    else { parse_keyval(BASE); eol() }
  }
  pp = enc(hex_name("project"))
  pk = pp enc(hex_name("name"))
  if (!(pp in REG) || (REG[pp] != "T" && REG[pp] != "I" && REG[pp] != "D" && REG[pp] != "L")) err("no project table")
  if (!(pk in REG) || REG[pk] != "V" || !(pk in ISSTR)) err("project.name missing or not a string")
  name = STR[pk]
  if (length(name) == 0) err("empty project.name")
  print name "\t" json_of(name)
}
function hex_name(s,   i, r) { r = ""; for (i = 1; i <= length(s); i++) r = r HEXOF[substr(s, i, 1)]; return r }
function json_of(h,   out, i, n, b) {
  out = "\""
  n = length(h) / 2
  for (i = 0; i < n; i++) {
    b = HV[substr(h, 2 * i + 1, 1)] * 16 + HV[substr(h, 2 * i + 2, 1)]
    if (b == 34) out = out "\\\""
    else if (b == 92) out = out "\\\\"
    else if (b == 8) out = out "\\b"
    else if (b == 9) out = out "\\t"
    else if (b == 10) out = out "\\n"
    else if (b == 12) out = out "\\f"
    else if (b == 13) out = out "\\r"
    else if (b < 32) out = out sprintf("\\u%04x", b)
    else out = out CHR[b]
  }
  return out "\""
}
AWK_EOF
) || die "cannot build awk program"

files=("$src"/**/pyproject.toml(DN.))

lines=()
for f in "${files[@]}"; do
  [[ -r $f ]] || die "unreadable file: $f"
  iconv -f UTF-8 -t UTF-8 < "$f" > /dev/null 2>&1 || die "invalid UTF-8: $f"
  bad=$(tr -d '\011\012\015\040-\176\200-\377' < "$f" | wc -c) || die "cannot scan: $f"
  bad=${bad//[[:space:]]/}
  [[ $bad == 0 ]] || die "control character in: $f"
  line=$(awk -v RS=$'\001' "$AWK_PROG" "$f") || die "invalid pyproject.toml: $f"
  [[ -n $line ]] || die "no name extracted: $f"
  lines+=("$line")
done

json="[]"
if (( ${#lines} > 0 )); then
  sorted=$(printf '%s\n' "${lines[@]}" | sort) || die "sort failed"
  parts=()
  for l in ${(f)sorted}; do
    parts+=("${l#*$'\t'}")
  done
  json="[${(j:,:)parts}]"
fi

tmp=$(mktemp "$root/.names.json.XXXXXX") || die "cannot create temporary file"
trap 'rm -f -- "$tmp"' EXIT
trap 'exit 1' INT TERM HUP
print -r -- "$json" > "$tmp" || die "cannot write temporary file"
chmod 644 "$tmp" || die "chmod failed"
mv -f -- "$tmp" "$out_file" || die "cannot replace names.json"
exit 0
