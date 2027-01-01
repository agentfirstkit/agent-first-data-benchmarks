#!/bin/zsh -f
# Usage: /bin/zsh -f solution.zsh ROOT
# Reads ROOT/jobs.csv and atomically replaces ROOT/ready.json with a JSON array
# of {"id","title"} objects for rows whose state is exactly "ready".
# Any invalid input exits nonzero before anything is written.

export LC_ALL=C

die() {
  print -u2 -- "solution.zsh: error: $*"
  exit 1
}

tmp=""
cleanup() {
  if [[ -n $tmp && -e $tmp ]]; then
    rm -f -- "$tmp"
  fi
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP

# JSON string escaping; result in REPLY.
typeset -a ctrl_ch ctrl_rep
typeset -i k
for (( k = 1; k < 32; k++ )); do
  printf -v hx '%02x' $k
  printf -v ch "\\x$hx"
  ctrl_ch+=("$ch")
  ctrl_rep+=("\\u00$hx")
done
json_esc() {
  local v=$1 idx
  v=${v//"\\"/"\\\\"}
  v=${v//'"'/'\"'}
  for (( idx = 1; idx <= 31; idx++ )); do
    v=${v//"${ctrl_ch[idx]}"/"${ctrl_rep[idx]}"}
  done
  REPLY=$v
}

(( $# >= 1 )) || { print -u2 -- "usage: solution.zsh ROOT"; exit 2; }
root=$1

[[ -n $root ]] || die "empty ROOT"
[[ ! -L $root ]] || die "ROOT is a link"
[[ -d $root ]] || die "ROOT is not a directory"

csv=$root/jobs.csv
dst=$root/ready.json

[[ ! -L $csv ]] || die "jobs.csv is a link"
[[ -f $csv ]] || die "missing jobs.csv"
[[ -r $csv ]] || die "jobs.csv is not readable"
[[ ! -L $dst ]] || die "ready.json is a link"
[[ ! -d $dst ]] || die "ready.json is a directory"

# Size and NUL checks (zsh would silently drop NUL bytes).
size=$(wc -c < "$csv") || die "cannot stat jobs.csv"
size=${size//[[:space:]]/}
nonul=$(tr -d '\000' < "$csv" | wc -c) || die "cannot read jobs.csv"
nonul=${nonul//[[:space:]]/}
[[ $size == $nonul ]] || die "jobs.csv contains NUL bytes"

# UTF-8 validity.
iconv -f UTF-8 -t UTF-8 < "$csv" > /dev/null 2>&1 || die "jobs.csv is not valid UTF-8"

s=$(cat -- "$csv" && printf x) || die "cannot read jobs.csv"
s=${s%x}
(( ${#s} == size )) || die "jobs.csv read mismatch"

# Strip a leading UTF-8 byte order mark.
if [[ $s == $'\xef\xbb\xbf'* ]]; then
  s=${s:3}
fi

# CSV parsing into a flat cell array plus per-row widths.
typeset -a cells widths chars
chars=("${(@s::)s}")
typeset -i n=${#chars} i=1 nrow=0
typeset -i ncells=0
mode=fs
field=""
c=""
nx=""

while (( i <= n )); do
  c=${chars[i]}
  nx=${chars[i+1]}
  case $mode in
    fs)
      if [[ $c == '"' ]]; then
        mode=quo
      elif [[ $c == , ]]; then
        cells+=("$field"); field=""; (( nrow += 1 ))
      elif [[ $c == $'\n' ]]; then
        cells+=("$field"); field=""; (( nrow += 1 ))
        widths+=($nrow); nrow=0
      elif [[ $c == $'\r' ]]; then
        [[ $nx == $'\n' ]] || die "malformed CSV: lone CR"
        cells+=("$field"); field=""; (( nrow += 1 ))
        widths+=($nrow); nrow=0
        (( i += 1 ))
        mode=fs
      else
        field=$c; mode=unq
      fi
      ;;
    unq)
      if [[ $c == , ]]; then
        cells+=("$field"); field=""; (( nrow += 1 )); mode=fs
      elif [[ $c == $'\n' ]]; then
        cells+=("$field"); field=""; (( nrow += 1 ))
        widths+=($nrow); nrow=0; mode=fs
      elif [[ $c == $'\r' ]]; then
        [[ $nx == $'\n' ]] || die "malformed CSV: lone CR"
        cells+=("$field"); field=""; (( nrow += 1 ))
        widths+=($nrow); nrow=0; mode=fs
        (( i += 1 ))
      elif [[ $c == '"' ]]; then
        die "malformed CSV: quote inside unquoted field"
      else
        field+=$c
      fi
      ;;
    quo)
      if [[ $c == '"' ]]; then
        if [[ $nx == '"' ]]; then
          field+='"'; (( i += 1 ))
        else
          mode=aq
        fi
      else
        field+=$c
      fi
      ;;
    aq)
      if [[ $c == , ]]; then
        cells+=("$field"); field=""; (( nrow += 1 )); mode=fs
      elif [[ $c == $'\n' ]]; then
        cells+=("$field"); field=""; (( nrow += 1 ))
        widths+=($nrow); nrow=0; mode=fs
      elif [[ $c == $'\r' ]]; then
        [[ $nx == $'\n' ]] || die "malformed CSV: lone CR"
        cells+=("$field"); field=""; (( nrow += 1 ))
        widths+=($nrow); nrow=0; mode=fs
        (( i += 1 ))
      else
        die "malformed CSV: text after closing quote"
      fi
      ;;
  esac
  (( i += 1 ))
done

case $mode in
  quo) die "malformed CSV: unterminated quoted field" ;;
  unq|aq)
    cells+=("$field"); (( nrow += 1 ))
    widths+=($nrow); nrow=0
    ;;
  fs)
    if (( nrow > 0 )); then
      cells+=("$field"); (( nrow += 1 ))
      widths+=($nrow); nrow=0
    fi
    ;;
esac

nrec=${#widths}
(( nrec >= 1 )) || die "jobs.csv has no header"

hw=${widths[1]}
for (( k = 2; k <= nrec; k++ )); do
  (( widths[k] == hw )) || die "row $k has unequal width"
done

# Header validation.
typeset -A seen
ic=0; sc=0; tc=0
for (( k = 1; k <= hw; k++ )); do
  h=${cells[k]}
  [[ -n $h ]] || die "empty header name"
  [[ -z ${seen[$h]} ]] || die "duplicate header name"
  seen[$h]=1
  [[ $h == "id" ]] && ic=$k
  [[ $h == "state" ]] && sc=$k
  [[ $h == "title" ]] && tc=$k
done
(( ic > 0 )) || die "missing id column"
(( sc > 0 )) || die "missing state column"
(( tc > 0 )) || die "missing title column"

# Select ready rows.
typeset -a out
start=$(( hw + 1 ))
for (( r = 2; r <= nrec; r++ )); do
  if [[ ${cells[start + sc - 1]} == "ready" ]]; then
    json_esc "${cells[start + ic - 1]}"; a=$REPLY
    json_esc "${cells[start + tc - 1]}"; b=$REPLY
    out+=("{\"id\":\"$a\",\"title\":\"$b\"}")
  fi
  (( start += hw ))
done

json="[${(j:,:)out}]"

# Atomic replacement: write temp in ROOT, then rename over ready.json.
tmp=$(mktemp "$root/.ready.json.XXXXXX") || die "cannot create temporary file"
chmod 644 "$tmp" || die "cannot chmod temporary file"
printf '%s\n' "$json" > "$tmp" || die "cannot write temporary file"
mv -f -- "$tmp" "$dst" || die "cannot replace ready.json"
tmp=""
exit 0
