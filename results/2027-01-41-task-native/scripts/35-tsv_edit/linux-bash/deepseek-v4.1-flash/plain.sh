#!/bin/bash

if [ "$#" -ne 2 ]; then
  exit 1
fi

root=$1
target_id=$2

if [ -z "$root" ]; then
  exit 1
fi
if [ ! -d "$root" ] || [ -L "$root" ]; then
  exit 1
fi

jobs="$root/jobs.tsv"
if [ ! -f "$jobs" ] || [ -L "$jobs" ]; then
  exit 1
fi

if ! iconv -f UTF-8 -t UTF-8 < "$jobs" > /dev/null 2>/dev/null; then
  exit 1
fi

set -o pipefail
last_nl=$(tail -c 1 -- "$jobs" | wc -l)
tail_status=$?
set +o pipefail
if [ "$tail_status" -ne 0 ]; then
  exit 1
fi
case "$last_nl" in
  0|1) ;;
  *) exit 1 ;;
esac

run_parser() {
  TARGET_ID="$target_id" FINAL_LF="$last_nl" WRITE_OUT="$1" awk '
function die(msg) {
  print "error: " msg > "/dev/stderr"
  fatal = 2
  exit 2
}
function start_record() {
  nf = 0
  rec_active = 1
  mode = 0
  pending_quote = 0
  pending_cr = 0
  field_quoted = 0
  cur_raw = ""
  cur_dec = ""
}
function reset_field() {
  mode = 0
  pending_quote = 0
  pending_cr = 0
  field_quoted = 0
  cur_raw = ""
  cur_dec = ""
}
function push_field() {
  nf++
  raw[nf] = cur_raw
  dec[nf] = cur_dec
  fq[nf] = field_quoted
  reset_field()
}
function emit_eol(eol) {
  if (!write_out) {
    return
  }
  if (eol == "\n") {
    printf "\n"
  } else if (eol == "\r\n") {
    printf "\r\n"
  }
}
function emit_record() {
  if (!write_out) {
    return
  }
  for (i = 1; i <= nf; i++) {
    if (i > 1) {
      printf "\t"
    }
    printf "%s", raw[i]
  }
  emit_eol(rec_eol)
}
function process_header() {
  if (nf < 2) {
    die("header must contain id and state")
  }
  for (i = 1; i <= nf; i++) {
    name = dec[i]
    if (name == "") {
      die("empty header name")
    }
    if (name in seen) {
      die("duplicate header name")
    }
    seen[name] = 1
    if (name == "id") {
      id_idx = i
    }
    if (name == "state") {
      state_idx = i
    }
  }
  if (id_idx == 0 || state_idx == 0) {
    die("header missing id or state")
  }
  header_nf = nf
  header_done = 1
  emit_record()
}
function process_data() {
  if (nf != header_nf) {
    die("wrong row width")
  }
  if (dec[id_idx] == target) {
    match_count++
    if (match_count > 1) {
      die("multiple matching records")
    }
    if (dec[state_idx] != "done") {
      need_change = 1
      if (fq[state_idx]) {
        raw[state_idx] = "\"done\""
      } else {
        raw[state_idx] = "done"
      }
    }
  }
  emit_record()
}
function finish_record(eol) {
  push_field()
  rec_eol = eol
  recno++
  if (recno == 1) {
    process_header()
  } else {
    process_data()
  }
  rec_active = 0
  nf = 0
  mode = 0
  pending_quote = 0
  pending_cr = 0
  field_quoted = 0
  cur_raw = ""
  cur_dec = ""
}
function feed_char(c) {
  if (!rec_active) {
    start_record()
  }
  if (pending_cr) {
    if (c == "\n") {
      finish_record("\r\n")
      return
    } else {
      die("bare CR outside quoted field")
    }
  }
  if (mode == 0) {
    if (c == "\"") {
      if (cur_raw != "") {
        die("quote inside unquoted field")
      }
      field_quoted = 1
      mode = 1
      pending_quote = 0
      cur_raw = c
      return
    } else if (c == "\t") {
      push_field()
      return
    } else if (c == "\n") {
      finish_record("\n")
      return
    } else if (c == "\r") {
      pending_cr = 1
      return
    } else {
      cur_raw = cur_raw c
      cur_dec = cur_dec c
      return
    }
  }
  if (mode == 1) {
    if (pending_quote) {
      if (c == "\"") {
        cur_raw = cur_raw c
        cur_dec = cur_dec "\""
        pending_quote = 0
        return
      } else {
        pending_quote = 0
        mode = 2
      }
    } else {
      if (c == "\"") {
        cur_raw = cur_raw c
        pending_quote = 1
        return
      } else {
        cur_raw = cur_raw c
        cur_dec = cur_dec c
        return
      }
    }
  }
  if (mode == 2) {
    if (c == "\t") {
      push_field()
      return
    } else if (c == "\n") {
      finish_record("\n")
      return
    } else if (c == "\r") {
      pending_cr = 1
      return
    } else {
      die("unexpected character after closing quote")
    }
  }
}
function feed_line(s,    i, len) {
  len = length(s)
  for (i = 1; i <= len; i++) {
    feed_char(substr(s, i, 1))
  }
}
function finalize_eof() {
  if (!rec_active) {
    return
  }
  if (pending_cr) {
    die("bare CR at end of file")
  }
  if (mode == 1) {
    if (pending_quote) {
      pending_quote = 0
      mode = 2
    } else {
      die("unterminated quoted field")
    }
  }
  finish_record("")
}
BEGIN {
  target = ENVIRON["TARGET_ID"]
  final_lf = ENVIRON["FINAL_LF"]
  write_out = ENVIRON["WRITE_OUT"]
  rec_active = 0
  recno = 0
  header_nf = 0
  id_idx = 0
  state_idx = 0
  match_count = 0
  need_change = 0
  fatal = 0
  rec_eol = ""
}
NR > 1 {
  feed_char("\n")
}
{
  feed_line($0)
}
END {
  if (fatal) {
    exit fatal
  }
  if (NR > 0 && final_lf == "1") {
    feed_char("\n")
  }
  if (fatal) {
    exit fatal
  }
  finalize_eof()
  if (fatal) {
    exit fatal
  }
  if (!header_done) {
    die("missing header")
  }
  if (match_count == 0) {
    die("no matching record")
  }
  if (match_count > 1) {
    die("multiple matching records")
  }
  if (!need_change) {
    exit 3
  }
  exit 0
}
' < "$jobs"
}

run_parser 0 > /dev/null
validation_status=$?
if [ "$validation_status" -eq 3 ]; then
  exit 0
fi
if [ "$validation_status" -ne 0 ]; then
  exit 1
fi

tmp=
cleanup() {
  if [ -n "$tmp" ] && [ -e "$tmp" ]; then
    rm -f -- "$tmp"
  fi
}
trap cleanup EXIT HUP INT TERM

tmp=$(mktemp -- "$root/.jobs.tsv.XXXXXX")
mktemp_status=$?
if [ "$mktemp_status" -ne 0 ] || [ -z "$tmp" ]; then
  exit 1
fi

run_parser 1 > "$tmp"
write_status=$?
if [ "$write_status" -ne 0 ]; then
  rm -f -- "$tmp"
  tmp=
  exit 1
fi

cat -- "$tmp" > "$jobs"
cat_status=$?
rm -f -- "$tmp"
tmp=
if [ "$cat_status" -ne 0 ]; then
  exit 1
fi
exit 0
