#!/bin/bash
# Reconcile the alert phase in ROOT/ticket.json from ROOT/signals.json,
# ROOT/east.json and ROOT/west.json. Exit 0 on success, nonzero otherwise.
# Only the phase value token of ticket.json is rewritten; all other bytes are kept.

die() {
  printf '%s\n' "error: $*" >&2
  exit 1
}

# Print the afdata type of PATH in FILE, or fail.
json_type() {
  local out
  out=$(afdata type "$1" "$2" --raw) || die "cannot read $2 in $1"
  printf '%s' "$out"
}

# Require a boolean PATH in FILE and print true or false.
json_bool() {
  local file=$1 path=$2 ty out
  ty=$(json_type "$file" "$path")
  [ "$ty" = boolean ] || die "$path in $(basename -- "$file") must be a boolean"
  out=$(afdata bool equals "$file" "$path" --equals-json true --raw) || die "cannot test $path in $(basename -- "$file")"
  case $out in
    true) printf 'true' ;;
    false) printf 'false' ;;
    *) die "unexpected result for $path" ;;
  esac
}

# Print true if the string at PATH in FILE equals the JSON string VALUE.
json_string_is() {
  local file=$1 path=$2 value=$3 out
  out=$(afdata bool equals "$file" "$path" --equals-json "\"$value\"" --raw) || die "cannot compare $path"
  case $out in
    true) return 0 ;;
    false) return 1 ;;
    *) die "unexpected comparison result for $path" ;;
  esac
}

# Print "START END" (1-based inclusive byte offsets) of the top-level "phase"
# string token in a JSON object already validated by afdata.
phase_token_span() {
  LC_ALL=C awk '
    BEGIN { RS = "\001" }
    function skipws(p,   c) {
      while (p <= n) {
        c = substr(s, p, 1)
        if (c == " " || c == "\t" || c == "\n" || c == "\r") p++
        else break
      }
      return p
    }
    function strend(p,   q, c) {
      q = p + 1
      while (q <= n) {
        c = substr(s, q, 1)
        if (c == "\\") q += 2
        else if (c == "\"") return q
        else q++
      }
      return 0
    }
    function hexval(h,   i, c, v) {
      v = 0
      for (i = 1; i <= length(h); i++) {
        c = tolower(substr(h, i, 1))
        v = v * 16 + index("0123456789abcdef", c) - 1
      }
      return v
    }
    function decode(raw,   out, i, c, d, cp) {
      out = ""
      i = 1
      while (i <= length(raw)) {
        c = substr(raw, i, 1)
        if (c == "\\") {
          d = substr(raw, i + 1, 1)
          if (d == "u") {
            cp = hexval(substr(raw, i + 2, 4))
            out = out (cp < 128 ? sprintf("%c", cp) : "?")
            i += 6
          } else {
            out = out d
            i += 2
          }
        } else {
          out = out c
          i++
        }
      }
      return out
    }
    function skipnested(p,   depth, c) {
      depth = 0
      while (p <= n) {
        c = substr(s, p, 1)
        if (c == "\"") { p = strend(p) + 1; continue }
        if (c == "{" || c == "[") depth++
        else if (c == "}" || c == "]") depth--
        p++
        if (depth == 0) return p
      }
      return p
    }
    {
      s = $0
      n = length(s)
      found = 0
      p = skipws(1)
      if (substr(s, p, 1) != "{") exit 1
      p = skipws(p + 1)
      if (substr(s, p, 1) == "}") exit 1
      while (1) {
        p = skipws(p)
        if (substr(s, p, 1) != "\"") exit 1
        q = strend(p)
        if (q == 0) exit 1
        key = decode(substr(s, p + 1, q - p - 1))
        p = skipws(q + 1)
        if (substr(s, p, 1) != ":") exit 1
        p = skipws(p + 1)
        c = substr(s, p, 1)
        if (c == "\"") {
          q = strend(p)
          if (q == 0) exit 1
          if (key == "phase" && !found) { found = 1; vs = p; ve = q }
          p = q + 1
        } else if (c == "{" || c == "[") {
          p = skipnested(p)
        } else {
          while (p <= n) {
            c = substr(s, p, 1)
            if (c == "," || c == "}" || c == " " || c == "\t" || c == "\n" || c == "\r") break
            p++
          }
        }
        p = skipws(p)
        c = substr(s, p, 1)
        if (c == ",") { p++; continue }
        if (c == "}") break
        exit 1
      }
      if (!found) exit 1
      print vs, ve
    }
  ' "$1"
}

[ "$#" -eq 1 ] || die "usage: $0 ROOT"
root=$1
[ -d "$root" ] && [ ! -L "$root" ] || die "ROOT is not a directory"

ticket="$root/ticket.json"
signals="$root/signals.json"
east="$root/east.json"
west="$root/west.json"

for f in "$ticket" "$signals"; do
  [ -f "$f" ] && [ ! -L "$f" ] || die "missing regular file $(basename -- "$f")"
  afdata type "$f" >/dev/null 2>&1 || die "malformed JSON in $(basename -- "$f")"
  [ "$(json_type "$f" "")" = object ] || die "$(basename -- "$f") root must be an object"
done

# Ticket phase: closed succeeds without other reads or changes.
[ "$(json_type "$ticket" /phase)" = string ] || die "phase must be a string"
if json_string_is "$ticket" /phase closed; then
  exit 0
fi
current=
if json_string_is "$ticket" /phase open; then
  current=open
elif json_string_is "$ticket" /phase paged; then
  current=paged
else
  die "unsupported phase"
fi

critical=$(json_bool "$signals" /critical)
muted=$(json_bool "$signals" /muted)

if [ "$muted" = true ]; then
  target=open
elif [ "$critical" = true ]; then
  target=paged
else
  for f in "$east" "$west"; do
    [ -f "$f" ] && [ ! -L "$f" ] || die "missing regular file $(basename -- "$f")"
    afdata type "$f" >/dev/null 2>&1 || die "malformed JSON in $(basename -- "$f")"
    [ "$(json_type "$f" "")" = object ] || die "$(basename -- "$f") root must be an object"
  done
  east_down=$(json_bool "$east" /down)
  west_down=$(json_bool "$west" /down)
  if [ "$east_down" = true ] && [ "$west_down" = true ]; then
    target=paged
  else
    target=open
  fi
fi

if [ "$target" = "$current" ]; then
  exit 0
fi

if [ "$current" = paged ] && [ "$target" = open ]; then
  [ "$(json_bool "$ticket" /acknowledged)" = true ] || die "paged to open requires acknowledged true"
fi

span=$(phase_token_span "$ticket") || die "cannot locate phase token"
set -- $span
start=$1
end=$2
case $start$end in
  *[!0-9]*|'') die "invalid token span" ;;
esac
[ "$start" -ge 1 ] && [ "$end" -ge "$start" ] || die "invalid token span"

tmp=$(mktemp "${TMPDIR:-/tmp}/ticket.XXXXXX.json") || die "cannot create temporary file"
trap 'rm -f -- "$tmp"' EXIT

head -c "$((start - 1))" -- "$ticket" >"$tmp" || die "write failed"
printf '"%s"' "$target" >>"$tmp" || die "write failed"
tail -c "+$((end + 1))" -- "$ticket" >>"$tmp" || die "write failed"

afdata type "$tmp" >/dev/null 2>&1 || die "rewritten JSON is invalid"
json_string_is "$tmp" /phase "$target" || die "rewritten phase is wrong"

cat -- "$tmp" >"$ticket" || die "cannot update ticket.json"
exit 0
