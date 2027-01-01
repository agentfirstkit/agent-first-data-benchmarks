#!/bin/zsh -f
emulate -L zsh

die() {
  print -u2 -r -- "error: $1"
  exit 1
}

parse_double_q() {
  local s=$1 start=$2
  local len=${#s} i=$((start + 1)) ch nxt out='' hex tmp cp
  while (( i <= len )); do
    ch=${s[$i]}
    if [[ $ch == '"' ]]; then
      DQ_DECODED=$out
      DQ_END=$i
      return 0
    fi
    if [[ $ch == '\' ]]; then
      (( i++ ))
      (( i <= len )) || return 1
      nxt=${s[$i]}
      case $nxt in
        '\') out+='\' ;;
        '"') out+='"' ;;
        /) out+='/' ;;
        ' ') out+=' ' ;;
        t) out+=$'\t' ;;
        n) out+=$'\n' ;;
        r) out+=$'\r' ;;
        a) out+=$'\a' ;;
        b) out+=$'\b' ;;
        v) out+=$'\v' ;;
        f) out+=$'\f' ;;
        e) out+=$'\e' ;;
        N) printf -v tmp '\\u0085'; out+=$tmp ;;
        _) printf -v tmp '\\u00a0'; out+=$tmp ;;
        L) printf -v tmp '\\u2028'; out+=$tmp ;;
        P) printf -v tmp '\\u2029'; out+=$tmp ;;
        0) return 1 ;;
        x)
          (( i + 2 <= len )) || return 1
          hex=${s[$((i + 1)),$((i + 2))]}
          [[ $hex == [0-9A-Fa-f][0-9A-Fa-f] ]] || return 1
          (( i += 2 ))
          printf -v tmp "\\u00$hex"
          [[ $tmp == $'\x00' ]] && return 1
          out+=$tmp
          ;;
        u)
          (( i + 4 <= len )) || return 1
          hex=${s[$((i + 1)),$((i + 4))]}
          [[ $hex == [0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f] ]] || return 1
          (( i += 4 ))
          cp=$(( 16#$hex ))
          if (( cp == 0 || (cp >= 0xD800 && cp <= 0xDFFF) )); then
            return 1
          fi
          printf -v tmp "\\u$hex"
          out+=$tmp
          ;;
        U)
          (( i + 8 <= len )) || return 1
          hex=${s[$((i + 1)),$((i + 8))]}
          [[ $hex == [0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f] ]] || return 1
          (( i += 8 ))
          cp=$(( 16#$hex ))
          if (( cp == 0 || cp > 0x10FFFF || (cp >= 0xD800 && cp <= 0xDFFF) )); then
            return 1
          fi
          printf -v tmp "\\U$hex"
          out+=$tmp
          ;;
        *) return 1 ;;
      esac
      (( i++ ))
    else
      out+=$ch
      (( i++ ))
    fi
  done
  return 1
}

parse_single_q() {
  local s=$1 start=$2
  local len=${#s} i=$((start + 1)) ch out=''
  while (( i <= len )); do
    ch=${s[$i]}
    if [[ $ch == "'" ]]; then
      if (( i + 1 <= len )) && [[ ${s[$((i + 1))]} == "'" ]]; then
        out+="'"
        (( i += 2 ))
      else
        SQ_DECODED=$out
        SQ_END=$i
        return 0
      fi
    else
      out+=$ch
      (( i++ ))
    fi
  done
  return 1
}

is_int_two() {
  local t=$1
  if [[ $t =~ '^\+?0*2$' ]]; then
    return 0
  fi
  if [[ $t =~ '^0x0*2$' ]]; then
    return 0
  fi
  if [[ $t =~ '^0o0*2$' ]]; then
    return 0
  fi
  return 1
}

(( $# == 1 )) || die "usage: solution.zsh ROOT"
root=$1
[[ -n $root ]] || die "empty root"
[[ -d $root && ! -L $root ]] || die "root is not a directory"
file="$root/build.yaml"
[[ -f $file && ! -L $file ]] || die "build.yaml is not a regular file"

iconv -f UTF-8 -t UTF-8 < "$file" > /dev/null 2>&1 || die "invalid UTF-8"

exec {fd}< "$file" || die "cannot open build.yaml"
content=''
IFS= read -r -u $fd -d '' content
st=$?
exec {fd}<&-
if (( st == 0 )); then
  die "NUL byte in input"
fi
if (( st != 1 )); then
  die "cannot read build.yaml"
fi

typeset -a bodies endings
rest=$content
while [[ $rest == *$'\n'* ]]; do
  raw=${rest%%$'\n'*}
  rest=${rest#*$'\n'}
  cr=''
  if [[ -n $raw && ${raw[-1]} == $'\r' ]]; then
    raw=${raw[1,-2]}
    cr=$'\r'
  fi
  bodies+=("$raw")
  endings+=("$cr"$'\n')
done
if [[ -n $rest ]]; then
  raw=$rest
  cr=''
  if [[ -n $raw && ${raw[-1]} == $'\r' ]]; then
    raw=${raw[1,-2]}
    cr=$'\r'
  fi
  bodies+=("$raw")
  endings+=("$cr")
fi

bom=''
if (( ${#bodies} >= 1 )); then
  if [[ -n ${bodies[1]} && ${bodies[1][1]} == $'\xef\xbb\xbf' ]]; then
    bom=$'\xef\xbb\xbf'
    if (( ${#bodies[1]} > 1 )); then
      bodies[1]=${bodies[1][2,-1]}
    else
      bodies[1]=''
    fi
  fi
fi

typeset -a sig_indent sig_key sig_vkind sig_token sig_tstart sig_tend sig_lineno
local _ln _len _i _ch _next _key _colon _rawkey _vpos _vkind _token _tstart _tend
local _j _c _prev _end _comment _vch _close _sp _first
local _dq_end _sq_end _dq_dec _sq_dec

for (( _ln = 1; _ln <= ${#bodies}; _ln++ )); do
  local line=${bodies[$_ln]}
  if [[ $line == *$'\r'* ]]; then
    die "bare carriage return"
  fi
  _len=${#line}
  _i=1
  while (( _i <= _len )) && [[ ${line[$_i]} == ' ' ]]; do
    (( _i++ ))
  done
  local indent=$((_i - 1))
  if (( _i > _len )); then
    continue
  fi
  _ch=${line[$_i]}
  if [[ $_ch == $'\t' ]]; then
    die "tab indentation"
  fi
  if [[ $_ch == '#' ]]; then
    continue
  fi

  if [[ $_ch == '-' ]]; then
    if (( _i == _len )) || [[ ${line[$((_i + 1))]} == ' ' || ${line[$((_i + 1))]} == $'\t' ]]; then
      die "sequence is not allowed"
    fi
  fi
  if [[ $_ch == '?' ]]; then
    if (( _i == _len )) || [[ ${line[$((_i + 1))]} == ' ' || ${line[$((_i + 1))]} == $'\t' ]]; then
      die "explicit key is not allowed"
    fi
  fi
  if [[ $_ch == ':' ]]; then
    if (( _i == _len )) || [[ ${line[$((_i + 1))]} == ' ' || ${line[$((_i + 1))]} == $'\t' ]]; then
      die "empty key"
    fi
  fi

  _key=''
  _colon=0
  if [[ $_ch == '"' ]]; then
    parse_double_q "$line" "$_i" || die "malformed double-quoted key"
    _key=$DQ_DECODED
    _dq_end=$DQ_END
    _j=$((_dq_end + 1))
    while (( _j <= _len )) && [[ ${line[$_j]} == ' ' || ${line[$_j]} == $'\t' ]]; do
      (( _j++ ))
    done
    (( _j <= _len )) && [[ ${line[$_j]} == ':' ]] || die "missing key colon"
    _colon=$_j
  elif [[ $_ch == "'" ]]; then
    parse_single_q "$line" "$_i" || die "malformed single-quoted key"
    _key=$SQ_DECODED
    _sq_end=$SQ_END
    _j=$((_sq_end + 1))
    while (( _j <= _len )) && [[ ${line[$_j]} == ' ' || ${line[$_j]} == $'\t' ]]; do
      (( _j++ ))
    done
    (( _j <= _len )) && [[ ${line[$_j]} == ':' ]] || die "missing key colon"
    _colon=$_j
  else
    _j=$_i
    while (( _j <= _len )); do
      _c=${line[$_j]}
      if [[ $_c == ':' ]]; then
        if (( _j == _len )) || [[ ${line[$((_j + 1))]} == ' ' || ${line[$((_j + 1))]} == $'\t' ]]; then
          _colon=$_j
          break
        fi
      elif [[ $_c == '#' ]] && (( _j > _i )); then
        _prev=${line[$((_j - 1))]}
        if [[ $_prev == ' ' || $_prev == $'\t' ]]; then
          break
        fi
      fi
      (( _j++ ))
    done
    (( _colon > 0 )) || die "missing key colon"
    (( _colon > _i )) || die "empty key"
    _rawkey=${line[$_i,$((_colon - 1))]}
    while [[ -n $_rawkey && ( ${_rawkey[-1]} == ' ' || ${_rawkey[-1]} == $'\t' ) ]]; do
      _rawkey=${_rawkey[1,-2]}
    done
    [[ -n $_rawkey ]] || die "empty key"
    _first=${_rawkey[1]}
    case $_first in
      '&'|'*'|'!'|'|'|'>'|'['|'{'|']'|'}'|','|'@'|'`'|'%') die "unsupported key syntax" ;;
    esac
    _key=$_rawkey
  fi

  if (( _colon < _len )) && [[ ${line[$((_colon + 1))]} != ' ' && ${line[$((_colon + 1))]} != $'\t' ]]; then
    die "invalid key colon"
  fi

  _vpos=$((_colon + 1))
  while (( _vpos <= _len )) && [[ ${line[$_vpos]} == ' ' || ${line[$_vpos]} == $'\t' ]]; do
    (( _vpos++ ))
  done

  _vkind='empty'
  _token=''
  _tstart=0
  _tend=0

  if (( _vpos <= _len )) && [[ ${line[$_vpos]} != '#' ]]; then
    _vch=${line[$_vpos]}
    if [[ $_vch == '"' ]]; then
      parse_double_q "$line" "$_vpos" || die "malformed double-quoted value"
      _dq_dec=$DQ_DECODED
      _close=$DQ_END
      _j=$((_close + 1))
      _sp=0
      while (( _j <= _len )) && [[ ${line[$_j]} == ' ' || ${line[$_j]} == $'\t' ]]; do
        (( _j++ ))
        (( _sp++ ))
      done
      if (( _j <= _len )); then
        if [[ ${line[$_j]} == '#' ]] && (( _sp > 0 )); then
          :
        else
          die "trailing data after quoted value"
        fi
      fi
      _vkind='double'
      _token=$_dq_dec
      _tstart=$_vpos
      _tend=$_close
    elif [[ $_vch == "'" ]]; then
      parse_single_q "$line" "$_vpos" || die "malformed single-quoted value"
      _sq_dec=$SQ_DECODED
      _close=$SQ_END
      _j=$((_close + 1))
      _sp=0
      while (( _j <= _len )) && [[ ${line[$_j]} == ' ' || ${line[$_j]} == $'\t' ]]; do
        (( _j++ ))
        (( _sp++ ))
      done
      if (( _j <= _len )); then
        if [[ ${line[$_j]} == '#' ]] && (( _sp > 0 )); then
          :
        else
          die "trailing data after quoted value"
        fi
      fi
      _vkind='single'
      _token=$_sq_dec
      _tstart=$_vpos
      _tend=$_close
    else
      _j=$_vpos
      _end=$_len
      _comment=0
      while (( _j <= _len )); do
        _c=${line[$_j]}
        if [[ $_c == '#' ]] && (( _j > _vpos )); then
          _prev=${line[$((_j - 1))]}
          if [[ $_prev == ' ' || $_prev == $'\t' ]]; then
            _end=$((_j - 1))
            _comment=1
            break
          fi
        fi
        if [[ $_c == ':' ]]; then
          if (( _j < _len )) && [[ ${line[$((_j + 1))]} == ' ' || ${line[$((_j + 1))]} == $'\t' ]]; then
            die "colon-space in plain value"
          fi
        fi
        (( _j++ ))
      done
      (( _comment == 1 )) || _end=$_len
      while (( _end >= _vpos )) && [[ ${line[$_end]} == ' ' || ${line[$_end]} == $'\t' ]]; do
        (( _end-- ))
      done
      (( _end >= _vpos )) || die "empty plain value"
      _token=${line[$_vpos,$_end]}
      _first=${_token[1]}
      case $_first in
        '&'|'*'|'!'|'|'|'>'|'['|'{'|']'|'}'|','|'@'|'`'|'%'|'"'|"'") die "unsupported value syntax" ;;
      esac
      if (( ${#_token} >= 2 )) && [[ $_first == '-' || $_first == '?' || $_first == ':' ]]; then
        if [[ ${_token[2]} == ' ' || ${_token[2]} == $'\t' ]]; then
          die "unsupported value syntax"
        fi
      fi
      _vkind='plain'
      _tstart=$_vpos
      _tend=$_end
    fi
  fi

  sig_indent+=("$indent")
  sig_key+=("$_key")
  sig_vkind+=("$_vkind")
  sig_token+=("$_token")
  sig_tstart+=("$_tstart")
  sig_tend+=("$_tend")
  sig_lineno+=("$_ln")
done

(( ${#sig_indent} > 0 )) || die "empty mapping"

typeset -a f_indent f_path f_depth f_id
typeset -A seen
local _stack=0 _next_fid=1 _n _I _popped _last_indent=-1 _last_can_child=0
local _last_key='' _target_sig=0 _target_count=0
local _fid _seen_key _fdepth _fpath _key2 _vk _enc _parent_path _parent_depth
local _enc_jobs='4:jobs' _enc_test='4:test' _enc_strategy='8:strategy' _enc_matrix='6:matrix'
local _target_parent='4:jobs4:test8:strategy6:matrix'

for (( _n = 1; _n <= ${#sig_indent}; _n++ )); do
  _I=${sig_indent[$_n]}
  if (( _stack == 0 )); then
    _stack=1
    f_indent[1]=$_I
    f_path[1]=''
    f_depth[1]=0
    f_id[1]=$_next_fid
    (( _next_fid++ ))
    _popped=0
  else
    _popped=0
    while (( _stack > 0 && _I < f_indent[$_stack] )); do
      (( _stack-- ))
      _popped=1
    done
    if (( _stack == 0 )); then
      die "inconsistent indentation"
    elif (( _I == f_indent[$_stack] )); then
      :
    else
      if (( _popped == 0 && _last_indent == f_indent[$_stack] && _last_can_child == 1 && _I > _last_indent )); then
        _parent_path=${f_path[$_stack]}
        _parent_depth=${f_depth[$_stack]}
        _enc="${#_last_key}:$_last_key"
        (( _stack++ ))
        f_indent[$_stack]=$_I
        f_path[$_stack]="${_parent_path}${_enc}"
        f_depth[$_stack]=$((_parent_depth + 1))
        f_id[$_stack]=$_next_fid
        (( _next_fid++ ))
      else
        die "inconsistent indentation"
      fi
    fi
  fi

  _key2=${sig_key[$_n]}
  _fid=${f_id[$_stack]}
  _seen_key="${_fid}:${#_key2}:$_key2"
  if (( ${+seen[$_seen_key]} )); then
    die "duplicate key"
  fi
  seen[$_seen_key]=1

  _fdepth=${f_depth[$_stack]}
  _fpath=${f_path[$_stack]}
  if (( _fdepth == 4 )) && [[ $_fpath == $_target_parent && $_key2 == 'retry' ]]; then
    (( _target_count++ ))
    _target_sig=$_n
  fi

  _vk=${sig_vkind[$_n]}
  if [[ $_vk == 'empty' ]]; then
    _last_can_child=1
  else
    _last_can_child=0
  fi
  _last_indent=$_I
  _last_key=$_key2
done

(( _target_count == 1 )) || die "target retry key missing or duplicated"
[[ ${sig_vkind[$_target_sig]} == 'plain' ]] || die "retry is not an integer"
is_int_two "${sig_token[$_target_sig]}" || die "retry is not integer 2"

local _tline=${sig_lineno[$_target_sig]}
local _body=${bodies[$_tline]}
local _ts=${sig_tstart[$_target_sig]}
local _te=${sig_tend[$_target_sig]}
local _newbody="${_body:0:$((_ts - 1))}3${_body:$_te}"
bodies[$_tline]=$_newbody

local out="$bom"
for (( _i = 1; _i <= ${#bodies}; _i++ )); do
  out+="${bodies[$_i]}${endings[$_i]}"
done

printf '%s' "$out" >| "$file" || die "cannot write build.yaml"
exit 0
