#!/bin/zsh -f
# Update the state of the unique record with id == ID to "done" in ROOT/jobs.tsv.

zmodload zsh/mapfile 2>/dev/null || {
  print -u2 -r -- "error: cannot load zsh/mapfile"
  exit 1
}

fail() {
  print -u2 -r -- "error: $1"
  exit 1
}

validate_utf8() {
  setopt localoptions no_multibyte extendedglob

  local b80=$'\x80'
  local b8f=$'\x8f'
  local b90=$'\x90'
  local b9f=$'\x9f'
  local ba0=$'\xa0'
  local bbf=$'\xbf'
  local bff=$'\xff'
  local bc2=$'\xc2'
  local bdf=$'\xdf'
  local be0=$'\xe0'
  local be1=$'\xe1'
  local bec=$'\xec'
  local bed=$'\xed'
  local bee=$'\xee'
  local bef=$'\xef'
  local bf0=$'\xf0'
  local bf1=$'\xf1'
  local bf3=$'\xf3'
  local bf4=$'\xf4'

  local ascii="[^${b80}-${bff}]"
  local seq2="[${bc2}-${bdf}][${b80}-${bbf}]"
  local seq3a="${be0}[${ba0}-${bbf}][${b80}-${bbf}]"
  local seq3b="[${be1}-${bec}][${b80}-${bbf}][${b80}-${bbf}]"
  local seq3c="${bed}[${b80}-${b9f}][${b80}-${bbf}]"
  local seq3d="[${bee}-${bef}][${b80}-${bbf}][${b80}-${bbf}]"
  local seq4a="${bf0}[${b90}-${bbf}][${b80}-${bbf}][${b80}-${bbf}]"
  local seq4b="[${bf1}-${bf3}][${b80}-${bbf}][${b80}-${bbf}][${b80}-${bbf}]"
  local seq4c="${bf4}[${b80}-${b8f}][${b80}-${bbf}][${b80}-${bbf}]"
  local pat="(${ascii}|${seq2}|${seq3a}|${seq3b}|${seq3c}|${seq3d}|${seq4a}|${seq4b}|${seq4c})#"

  local s=$raw_data
  local n=${#s}
  local off=0 take end lead k b leadb expect c part
  local CH=1024

  while (( off < n )); do
    take=$CH
    if (( off + take > n )); then
      take=$(( n - off ))
    fi
    end=$(( off + take ))

    if (( end < n && take > 0 )); then
      c=${s[end]}
      b=$(( #c ))
      if (( b >= 0x80 )); then
        k=0
        while (( k <= 3 )); do
          c=${s[$(( end - k ))]}
          b=$(( #c ))
          if (( b < 0x80 || b > 0xBF )); then
            break
          fi
          (( k++ ))
        done
        if (( k <= 3 )); then
          lead=$(( end - k ))
          c=${s[lead]}
          leadb=$(( #c ))
          if (( leadb >= 0xC2 && leadb <= 0xDF )); then
            expect=2
          elif (( leadb >= 0xE0 && leadb <= 0xEF )); then
            expect=3
          elif (( leadb >= 0xF0 && leadb <= 0xF4 )); then
            expect=4
          else
            expect=0
          fi
          if (( expect > 0 && k + 1 < expect && lead > off + 1 )); then
            take=$(( lead - 1 - off ))
          fi
        fi
      fi
    fi

    part=${s:$off:$take}
    if [[ $part != ${~pat} ]]; then
      return 1
    fi
    (( off += take ))
  done

  return 0
}

main() {
  emulate -L zsh
  setopt no_multibyte extendedglob

  (( $# == 2 )) || fail "usage: solution.zsh ROOT ID"

  local root=$1
  local target_id=$2
  local jobfile root_check

  [[ -n $root ]] || fail "empty ROOT"
  root_check=$root
  while [[ $root_check == */ && $root_check != / ]]; do
    root_check=${root_check%/}
  done
  [[ -n $root_check && -d $root_check && ! -L $root_check ]] || fail "ROOT is not a directory"
  jobfile="${root_check}/jobs.tsv"
  [[ -f $jobfile && ! -L $jobfile && -r $jobfile ]] || fail "missing or invalid jobs.tsv"

  raw_data=$mapfile[$jobfile]
  local n=${#raw_data}

  if (( n == 0 )); then
    fail "empty jobs.tsv"
  fi

  validate_utf8 || fail "invalid UTF-8"

  local tab=$'\t'
  local lf=$'\n'
  local cr=$'\r'
  local dq='"'
  local special_pat="[${tab}${lf}${cr}${dq}]"
  local qspecial_pat="[${dq}${cr}${lf}]"

  local -a all_lines
  all_lines=("${(@f)raw_data}")
  local lf_count=$(( ${#all_lines[@]} - 1 ))
  local total_phys=$lf_count
  if [[ -n ${all_lines[$(( lf_count + 1 ))]} ]]; then
    (( total_phys++ ))
  fi

  local -a header_names
  header_names=()

  local next_line=1 next_abs=1 rest rest_abs
  local row=0 field_idx=0 field_start=0 raw_end=0 quoted=0
  local closed=0 need_value=0 record_done=0 c val prefix chunk
  local id_col=0 state_col=0 header_width=0
  local row_id="" row_state=""
  local row_state_start=0 row_state_end=0 row_state_quoted=0
  local match_count=0 target_state_start=0 target_state_end=0
  local target_state_quoted=0 target_state_value=""
  local existing

  while (( next_line <= total_phys )); do
    (( row++ ))
    rest=${all_lines[$next_line]}
    if (( next_line <= lf_count )); then
      rest+=$'\n'
    fi
    rest_abs=$next_abs
    (( next_abs += ${#rest} ))
    (( next_line++ ))

    field_idx=0
    row_id=""
    row_state=""
    row_state_start=0
    row_state_end=0
    row_state_quoted=0
    record_done=0

    while (( record_done == 0 )); do
      (( field_idx++ ))
      field_start=$rest_abs
      quoted=0
      val=""
      need_value=0
      if (( row == 1 )); then
        need_value=1
      elif (( field_idx == id_col || field_idx == state_col )); then
        need_value=1
      fi

      if [[ -n $rest && ${rest[1]} == '"' ]]; then
        quoted=1
        rest=${rest:1}
        (( rest_abs++ ))
        closed=0
        while (( closed == 0 )); do
          if [[ -z $rest ]]; then
            if (( next_line <= total_phys )); then
              rest=${all_lines[$next_line]}
              if (( next_line <= lf_count )); then
                rest+=$'\n'
              fi
              rest_abs=$next_abs
              (( next_abs += ${#rest} ))
              (( next_line++ ))
            else
              fail "unterminated quoted field"
            fi
          fi
          chunk=${rest%%${~qspecial_pat}*}
          if [[ -n $chunk ]]; then
            if (( need_value )); then
              val+=$chunk
            fi
            rest=${rest:${#chunk}}
            (( rest_abs += ${#chunk} ))
          fi
          if [[ -z $rest ]]; then
            continue
          fi
          c=${rest[1]}
          if [[ $c == '"' ]]; then
            if (( ${#rest} >= 2 )) && [[ ${rest[2]} == '"' ]]; then
              if (( need_value )); then
                val+='"'
              fi
              rest=${rest:2}
              (( rest_abs += 2 ))
            else
              rest=${rest:1}
              (( rest_abs++ ))
              closed=1
            fi
          elif [[ $c == $'\r' ]]; then
            if (( ${#rest} < 2 )) || [[ ${rest[2]} != $'\n' ]]; then
              fail "bare carriage return"
            fi
            if (( need_value )); then
              val+=$'\r\n'
            fi
            rest=${rest:2}
            (( rest_abs += 2 ))
          else
            if (( need_value )); then
              val+=$'\n'
            fi
            rest=${rest:1}
            (( rest_abs++ ))
          fi
        done
        if [[ -n $rest ]]; then
          c=${rest[1]}
          if [[ $c != $'\t' && $c != $'\n' && $c != $'\r' ]]; then
            fail "character after closing quote"
          fi
        fi
      else
        prefix=${rest%%${~special_pat}*}
        if [[ -n $prefix ]]; then
          if (( need_value )); then
            val+=$prefix
          fi
          rest=${rest:${#prefix}}
          (( rest_abs += ${#prefix} ))
        fi
        if [[ -n $rest && ${rest[1]} == '"' ]]; then
          fail "quote in unquoted field"
        fi
      fi

      raw_end=$(( rest_abs - 1 ))

      if (( row == 1 )); then
        if [[ -z $val ]]; then
          fail "empty header name"
        fi
        for existing in "${header_names[@]}"; do
          if [[ $existing == "$val" ]]; then
            fail "duplicate header name"
          fi
        done
        header_names+=("$val")
        if [[ $val == "id" ]]; then
          id_col=$field_idx
        elif [[ $val == "state" ]]; then
          state_col=$field_idx
        fi
      else
        if (( field_idx == id_col )); then
          row_id=$val
        fi
        if (( field_idx == state_col )); then
          row_state=$val
          row_state_start=$field_start
          row_state_end=$raw_end
          row_state_quoted=$quoted
        fi
      fi

      if [[ -z $rest ]]; then
        record_done=1
      elif [[ ${rest[1]} == $'\t' ]]; then
        rest=${rest:1}
        (( rest_abs++ ))
      elif [[ ${rest[1]} == $'\n' ]]; then
        rest=${rest:1}
        (( rest_abs++ ))
        record_done=1
      elif [[ ${rest[1]} == $'\r' ]]; then
        if (( ${#rest} < 2 )) || [[ ${rest[2]} != $'\n' ]]; then
          fail "bare carriage return"
        fi
        rest=${rest:2}
        (( rest_abs += 2 ))
        record_done=1
      else
        fail "malformed field delimiter"
      fi
    done

    if (( row == 1 )); then
      header_width=$field_idx
      (( id_col > 0 )) || fail "missing id header"
      (( state_col > 0 )) || fail "missing state header"
    else
      if (( field_idx != header_width )); then
        fail "wrong row width"
      fi
      if [[ $row_id == "$target_id" ]]; then
        (( match_count++ ))
        if (( match_count == 1 )); then
          target_state_start=$row_state_start
          target_state_end=$row_state_end
          target_state_quoted=$row_state_quoted
          target_state_value=$row_state
        else
          fail "multiple matching records"
        fi
      fi
    fi
  done

  (( row >= 1 )) || fail "empty jobs.tsv"
  (( match_count == 1 )) || fail "missing matching record"

  if [[ $target_state_value == "done" ]]; then
    exit 0
  fi

  [[ -w $jobfile ]] || fail "jobs.tsv is not writable"

  local replacement="done"
  if (( target_state_quoted )); then
    replacement='"done"'
  fi

  local pre="" suf="" new_data
  if (( target_state_start > 1 )); then
    pre=${raw_data[1,$(( target_state_start - 1 ))]}
  fi
  if (( target_state_end < n )); then
    suf=${raw_data[$(( target_state_end + 1 )),-1]}
  fi

  new_data="${pre}${replacement}${suf}"
  if ! print -rn -- "$new_data" > "$jobfile"; then
    fail "failed to write jobs.tsv"
  fi

  exit 0
}

main "$@"
