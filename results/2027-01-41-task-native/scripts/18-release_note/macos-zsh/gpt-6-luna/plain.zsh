#!/bin/zsh

# One-time, byte-preserving package.json version edit.

fail() {
  print -u2 -r -- "solution.zsh: $1"
  exit 1
}

if (( $# != 2 )); then
  fail 'usage: solution.zsh ROOT VERSION'
fi

root=$1
version=$2
if [[ -z $root ]]; then
  fail 'ROOT must be a directory path'
fi
# Keep option-like relative paths unambiguous for utilities.
if [[ $root != /* ]]; then
  root="./$root"
fi

if [[ ! -d $root ]]; then
  fail 'ROOT is not a directory'
fi

# Require nonempty decimal components separated by at least one dot.
if [[ -z $version ]]; then
  fail 'VERSION must be dotted numeric'
fi
vlen=${#version}
vdots=0
vprevdot=1
for (( vi = 1; vi <= vlen; vi++ )); do
  vc=${version[$vi]}
  if [[ $vc == [0123456789] ]]; then
    vprevdot=0
  elif [[ $vc == '.' ]]; then
    if (( vprevdot )); then
      fail 'VERSION must be dotted numeric'
    fi
    (( vdots += 1 ))
    vprevdot=1
  else
    fail 'VERSION must be dotted numeric'
  fi
done
if (( vprevdot || vdots == 0 )); then
  fail 'VERSION must be dotted numeric'
fi

file="$root/package.json"
if [[ ! -f $file || ! -r $file ]]; then
  fail 'package.json must be a readable regular file'
fi

# Validate UTF-8 before parsing. No transformed copy is ever written back.
if iconv -f UTF-8 -t UTF-8 "$file" >/dev/null 2>&1; then
  :
else
  fail 'package.json is not valid UTF-8'
fi

# read -d '' stops at an embedded NUL; EOF (status 1) is the normal case.
if IFS= read -r -d '' json < "$file"; then
  fail 'package.json contains a NUL byte'
fi

# Recursive-descent JSON parser. Positions are Zsh string positions, and all
# slicing is from the original input so every byte outside the value survives.
_j=$json
_jn=${#_j}
_jp=1
_jerr=0
_jstr=''
_jstr_end=0
_jhexcode=0
_jlast_type=''
_jlast_bool=0
_jlast_start=0
_jlast_end=0
_jhas_private=0
_jprivate_ok=0
_jhas_version=0
_jversion_ok=0
_jversion_start=0
_jversion_end=0

_j_skip_ws() {
  while (( _jp <= _jn )); do
    _jc=${_j[_jp]}
    if [[ $_jc == ' ' || $_jc == $'\t' || $_jc == $'\r' || $_jc == $'\n' ]]; then
      _jp=$((_jp + 1))
    else
      break
    fi
  done
}

_j_hex4() {
  _jhexcode=0
  _jhextext=''
  for (( _jhi = 0; _jhi < 4; _jhi++ )); do
    if (( _jp > _jn )); then
      return 1
    fi
    _jhc=${_j[_jp]}
    case $_jhc in
      [0123456789]) _jhv=$(( _jhc )) ;;
      [aA]) _jhv=10 ;;
      [bB]) _jhv=11 ;;
      [cC]) _jhv=12 ;;
      [dD]) _jhv=13 ;;
      [eE]) _jhv=14 ;;
      [fF]) _jhv=15 ;;
      *) return 1 ;;
    esac
    _jhexcode=$((_jhexcode * 16 + _jhv))
    _jhextext+=$_jhc
    _jp=$((_jp + 1))
  done
  return 0
}

_j_parse_string() {
  if (( _jp > _jn )) || [[ ${_j[_jp]} != '"' ]]; then
    return 1
  fi
  _jp=$((_jp + 1))
  _jstr=''
  while (( _jp <= _jn )); do
    _jc=${_j[_jp]}
    if [[ $_jc == '"' ]]; then
      _jp=$((_jp + 1))
      _jstr_end=$((_jp - 1))
      return 0
    fi
    if [[ $_jc == [[:cntrl:]] ]]; then
      return 1
    fi
    if [[ $_jc == $'\\' ]]; then
      _jp=$((_jp + 1))
      if (( _jp > _jn )); then
        return 1
      fi
      _je=${_j[_jp]}
      _jp=$((_jp + 1))
      case $_je in
        '"'|$'\\'|'/') _jstr+=$'\001' ;;
        b|f|n|r|t) _jstr+=$'\001' ;;
        u)
          if ! _j_hex4; then
            return 1
          fi
          if (( _jhexcode >= 55296 && _jhexcode <= 56319 )); then
            if (( _jp + 5 > _jn )) || [[ ${_j[_jp]} != $'\\' || ${_j[$((_jp + 1))]} != u ]]; then
              return 1
            fi
            _jp=$((_jp + 2))
            if ! _j_hex4; then
              return 1
            fi
            if (( _jhexcode < 56320 || _jhexcode > 57343 )); then
              return 1
            fi
            _jstr+=$'\001'
          elif (( _jhexcode >= 56320 && _jhexcode <= 57343 )); then
            return 1
          elif (( _jhexcode >= 32 && _jhexcode <= 126 )); then
            # The final two hex digits encode this printable ASCII code point.
            printf -v _jchar '%b' "\\x${_jhextext[3,4]}"
            _jstr+=$_jchar
          else
            _jstr+=$'\001'
          fi
          ;;
        *) return 1 ;;
      esac
    else
      if [[ $_jc == [[:ascii:]] ]]; then
        _jstr+=$_jc
      else
        _jstr+=$'\001'
      fi
      _jp=$((_jp + 1))
    fi
  done
  return 1
}

_j_consume_literal() {
  _jliteral=$1
  _jllen=${#_jliteral}
  if (( _jp + _jllen - 1 > _jn )); then
    return 1
  fi
  for (( _jli = 1; _jli <= _jllen; _jli++ )); do
    if [[ ${_j[_jp + _jli - 1]} != ${_jliteral[_jli]} ]]; then
      return 1
    fi
  done
  _jp=$((_jp + _jllen))
  return 0
}

_j_parse_number() {
  if (( _jp <= _jn )) && [[ ${_j[_jp]} == '-' ]]; then
    _jp=$((_jp + 1))
  fi
  if (( _jp > _jn )); then
    return 1
  fi
  _jc=${_j[_jp]}
  if [[ $_jc == '0' ]]; then
    _jp=$((_jp + 1))
    if (( _jp <= _jn )) && [[ ${_j[_jp]} == [0123456789] ]]; then
      return 1
    fi
  elif [[ $_jc == [123456789] ]]; then
    while (( _jp <= _jn )) && [[ ${_j[_jp]} == [0123456789] ]]; do
      _jp=$((_jp + 1))
    done
  else
    return 1
  fi
  if (( _jp <= _jn )) && [[ ${_j[_jp]} == '.' ]]; then
    _jp=$((_jp + 1))
    if (( _jp > _jn )) || [[ ${_j[_jp]} != [0123456789] ]]; then
      return 1
    fi
    while (( _jp <= _jn )) && [[ ${_j[_jp]} == [0123456789] ]]; do
      _jp=$((_jp + 1))
    done
  fi
  if (( _jp <= _jn )) && [[ ${_j[_jp]} == [eE] ]]; then
    _jp=$((_jp + 1))
    if (( _jp <= _jn )) && [[ ${_j[_jp]} == [+-] ]]; then
      _jp=$((_jp + 1))
    fi
    if (( _jp > _jn )) || [[ ${_j[_jp]} != [0123456789] ]]; then
      return 1
    fi
    while (( _jp <= _jn )) && [[ ${_j[_jp]} == [0123456789] ]]; do
      _jp=$((_jp + 1))
    done
  fi
  _jlast_type=number
  _jlast_bool=0
  return 0
}

_j_parse_array() {
  _jp=$((_jp + 1))
  _j_skip_ws
  if (( _jp <= _jn )) && [[ ${_j[_jp]} == ']' ]]; then
    _jp=$((_jp + 1))
    return 0
  fi
  while true; do
    _j_parse_value || return 1
    _j_skip_ws
    if (( _jp > _jn )); then
      return 1
    fi
    _jc=${_j[_jp]}
    if [[ $_jc == ']' ]]; then
      _jp=$((_jp + 1))
      return 0
    elif [[ $_jc == ',' ]]; then
      _jp=$((_jp + 1))
      _j_skip_ws
      if (( _jp > _jn )) || [[ ${_j[_jp]} == ']' ]]; then
        return 1
      fi
    else
      return 1
    fi
  done
}

_j_parse_object() {
  local _jrootflag _jkey
  _jrootflag=$1
  _jp=$((_jp + 1))
  _j_skip_ws
  if (( _jp <= _jn )) && [[ ${_j[_jp]} == '}' ]]; then
    _jp=$((_jp + 1))
    return 0
  fi
  while true; do
    if ! _j_parse_string; then
      return 1
    fi
    _jkey=$_jstr
    _j_skip_ws
    if (( _jp > _jn )) || [[ ${_j[_jp]} != ':' ]]; then
      return 1
    fi
    _jp=$((_jp + 1))
    _j_skip_ws
    _j_parse_value || return 1
    if (( _jrootflag )); then
      if [[ $_jkey == private ]]; then
        _jhas_private=1
        if [[ $_jlast_type == boolean ]] && (( _jlast_bool )); then
          _jprivate_ok=1
        else
          _jprivate_ok=0
        fi
      elif [[ $_jkey == version ]]; then
        _jhas_version=1
        if [[ $_jlast_type == string ]]; then
          _jversion_ok=1
          _jversion_start=$_jlast_start
          _jversion_end=$_jlast_end
        else
          _jversion_ok=0
        fi
      fi
    fi
    _j_skip_ws
    if (( _jp > _jn )); then
      return 1
    fi
    _jc=${_j[_jp]}
    if [[ $_jc == '}' ]]; then
      _jp=$((_jp + 1))
      return 0
    elif [[ $_jc == ',' ]]; then
      _jp=$((_jp + 1))
      _j_skip_ws
      if (( _jp > _jn )) || [[ ${_j[_jp]} == '}' ]]; then
        return 1
      fi
    else
      return 1
    fi
  done
}

_j_parse_value() {
  _j_skip_ws
  if (( _jp > _jn )); then
    return 1
  fi
  _jlast_start=$_jp
  _jc=${_j[_jp]}
  if [[ $_jc == '"' ]]; then
    if ! _j_parse_string; then
      return 1
    fi
    _jlast_type=string
    _jlast_bool=0
    _jlast_end=$_jstr_end
    return 0
  elif [[ $_jc == '{' ]]; then
    _j_parse_object 0 || return 1
    _jlast_type=object
  elif [[ $_jc == '[' ]]; then
    _j_parse_array || return 1
    _jlast_type=array
  elif [[ $_jc == 't' ]]; then
    _j_consume_literal true || return 1
    _jlast_type=boolean
    _jlast_bool=1
  elif [[ $_jc == 'f' ]]; then
    _j_consume_literal false || return 1
    _jlast_type=boolean
    _jlast_bool=0
  elif [[ $_jc == 'n' ]]; then
    _j_consume_literal null || return 1
    _jlast_type=null
    _jlast_bool=0
  else
    _j_parse_number || return 1
  fi
  _jlast_end=$((_jp - 1))
  return 0
}

_j_skip_ws
if (( _jp > _jn )) || [[ ${_j[_jp]} != '{' ]]; then
  fail 'package.json must contain a JSON object'
fi
_j_parse_object 1 || fail 'package.json contains invalid JSON'
_j_skip_ws
if (( _jp <= _jn )); then
  fail 'package.json contains trailing data'
fi
if (( ! _jhas_private || ! _jprivate_ok )); then
  fail 'package.json top-level private must be boolean true'
fi
if (( ! _jhas_version || ! _jversion_ok )); then
  fail 'package.json top-level version must be a string'
fi

# Replace precisely the existing JSON string token. VERSION contains only
# digits and dots, so no JSON escaping is needed.
if (( _jversion_start > 1 )); then
  new_json=${_j[1,$((_jversion_start - 1))]}
else
  new_json=''
fi
new_json+="\"$version\""
if (( _jversion_end < _jn )); then
  new_json+=${_j[$((_jversion_end + 1)),_jn]}
fi

if [[ $new_json == $json ]]; then
  exit 0
fi

if print -rn -- "$new_json" > "$file"; then
  :
else
  fail 'could not write updated package.json'
fi
exit 0
