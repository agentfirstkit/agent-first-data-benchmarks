#!/bin/zsh -f
# Validate pyproject.toml files and atomically write names.json.

emulate -L zsh
setopt extended_glob
setopt null_glob
setopt multibyte
unset LC_ALL
export LC_CTYPE=en_US.UTF-8 LC_COLLATE=C

fail() { print -u2 -r -- "$1"; exit 1; }
cleanup_temp() {
  if [[ -n ${tmp-} && -e $tmp ]]; then
    rm -f "$tmp"
    cleanup_rc=$?
    (( cleanup_rc == 0 )) || print -u2 -r -- 'could not remove temporary output file'
  fi
}

[[ $# -ge 1 ]] || fail 'usage: solution.zsh ROOT [ARGS...]'
root=$1
[[ $root == /* ]] || root="$PWD/$root"
[[ -d "$root" ]] || fail "ROOT is not a directory: $root"
[[ -d "$root/src" ]] || fail "missing src directory: $root/src"
[[ ! -d "$root/names.json" ]] || fail 'names.json is a directory'

# Parser state. Character indexing is Unicode-aware after iconv validates UTF-8.
T= P= N= CURRENT= NAME= NAME_COUNT=0 BAD=0
nextc() { C=${T[P]}; (( P++ )); }
peek() { C=${T[P]}; }
ws() {
  while (( P <= N )); do
    peek
    case $C in
      ' '|$'\t'|$'\r'|$'\n') (( P++ ));;
      '#') while (( P <= N )); do peek; (( P++ )); [[ $C == $'\n' ]] && break; done;;
      *) break;;
    esac
  done
}
syntax_error() { BAD=1; return 1; }
hws() {
  while (( P <= N )); do
    peek
    [[ $C == ' ' || $C == $'\t' ]] || break
    (( P++ ))
  done
}
append_string_char() {
  if [[ $1 == $'\U000F0000' ]]; then S+=$'\U000F0001'$'\U000F0000'
  elif [[ $1 == $'\U000F0001' ]]; then S+=$'\U000F0001'$'\U000F0001'
  else S+=$1
  fi
}
end_statement() {
  while (( P <= N )); do
    peek
    [[ $C == ' ' || $C == $'\t' || $C == $'\r' ]] || break
    (( P++ ))
  done
  if [[ ${T[P]} == '#' ]]; then
    while (( P <= N )); do peek; (( P++ )); [[ $C == $'\n' ]] && return 0; done
    return 0
  fi
  if [[ ${T[P]} == $'\n' ]]; then (( P++ )); return 0; fi
  (( P > N ))
}

# Parse a TOML quoted key/string. Result is S; supports TOML escapes and
# multiline strings, including basic-string line continuation.
string_value() {
  local q triple basic esc h cp ch runq
  S=''
  peek; q=$C; (( P++ )); basic=0; [[ $q == '"' ]] && basic=1
  triple=0
  if [[ ${T[P]} == "$q" && ${T[P+1]} == "$q" ]]; then triple=1; (( P+=2 )); fi
  if (( triple )); then
    if [[ ${T[P]} == $'\n' ]]; then (( P++ )); elif [[ ${T[P]} == $'\r' && ${T[P+1]} == $'\n' ]]; then (( P+=2 )); fi
  fi
  while (( P <= N )); do
    peek
    if (( triple )); then
      if [[ $C == "$q" && ${T[P+1]} == "$q" && ${T[P+2]} == "$q" ]]; then
        runq=3
        if [[ ${T[P+3]} == "$q" ]]; then runq=4; fi
        if [[ ${T[P+4]} == "$q" ]]; then runq=5; fi
        (( P+=runq ))
        (( runq > 3 )) && S+="${(l:$((runq-3)):::)q}"
        return 0
      fi
    elif [[ $C == "$q" ]]; then (( P++ )); return 0
    fi
    (( P++ ))
    if (( basic )) && [[ $C == $'\x5c' ]]; then
      if (( P > N )); then return 1; fi
      peek; esc=$C; (( P++ ))
      case $esc in
        b) S+=$'\b';; t) S+=$'\t';; n) S+=$'\n';; f) S+=$'\f';; r) S+=$'\r';; '"') S+='"';; $'\x5c') S+=$'\x5c';;
        $'\n'|$'\r')
          (( triple )) || return 1
          while (( P <= N )); do peek; [[ $C == ' ' || $C == $'\t' || $C == $'\r' || $C == $'\n' ]] || break; (( P++ )); done;;
        u|U)
          local count=4; [[ $esc == U ]] && count=8
          h=${T[P,$((P+count-1))]}; (( P+=count ))
          [[ $h == [0-9A-Fa-f]## ]] || return 1
          (( ${#h} == count )) || return 1
          cp=$(( 16#$h )); (( cp <= 0x10ffff && (cp < 0xd800 || cp > 0xdfff) )) || return 1
          if (( cp == 0 )); then S+=$'\U000F0000'
          else
            printf -v ch '%b' "\\U${(l:8::0:)h}"
            append_string_char "$ch"
          fi;;
        *) return 1;;
      esac
    else
      if [[ $C == $'\r' ]]; then
        (( triple )) && [[ ${T[P]} == $'\n' ]] || return 1
        (( P++ )); C=$'\n'
      fi
      if (( ! triple )) && [[ $C == $'\n' ]]; then return 1; fi
      if [[ $C == [[:cntrl:]] && $C != $'\t' && $C != $'\n' ]]; then return 1; fi
      append_string_char "$C"
    fi
  done
  return 1
}

parse_key() {
  local c
  peek
  case $C in
    '"'|"'") string_value || return 1;;
    [A-Za-z0-9_-])
      S=''
      while (( P <= N )); do peek; [[ $C == [A-Za-z0-9_-] ]] || break; S+=$C; (( P++ )); done;;
    *) return 1;;
  esac
}
parse_keypath() {
  KEY_PATH=''; KEY_SEGMENTS=()
  hws; parse_key || return 1; KEY_PATH=$S; KEY_SEGMENTS+=( "$S" )
  while true; do
    hws; [[ ${T[P]} == '.' ]] || break; (( P++ )); hws; parse_key || return 1
    KEY_PATH+=".$S"; KEY_SEGMENTS+=( "$S" )
  done
}
encode_segments() {
  ENCODED=''
  local segment
  for segment in "$@"; do ENCODED+="${#segment}:$segment;"; done
}

parse_value() {
  local c atom first inlinekey childtype childstr inlinecount inlineval inlinetype inlineid prior
  local -a inlineseen
  ws; (( P <= N )) || return 1
  peek
  case $C in
    '"'|"'") string_value || return 1; VTYPE=string; VSTRING=$S; return 0;;
    '[')
      (( P++ )); ws
      if [[ ${T[P]} == ']' ]]; then (( P++ )); VTYPE=array; return 0; fi
      while true; do
        parse_value || return 1; ws
        if [[ ${T[P]} == ']' ]]; then (( P++ )); break; fi
        [[ ${T[P]} == ',' ]] || return 1; (( P++ )); ws
        [[ ${T[P]} == ']' ]] && { (( P++ )); break; }
      done
      VTYPE=array; return 0;;
    '{')
      (( P++ )); hws
      [[ ${T[P]} != $'\n' && ${T[P]} != $'\r' && ${T[P]} != '#' ]] || return 1
      inlinecount=0; inlineval=''; inlinetype=''; inlineseen=()
      if [[ ${T[P]} == '}' ]]; then (( P++ )); VTYPE=inline; INLINE_COUNT=0; INLINE_NAME=''; INLINE_TYPE=''; return 0; fi
      while true; do
        parse_keypath || return 1
        encode_segments "${KEY_SEGMENTS[@]}"; inlineid=$ENCODED
        for prior in "${inlineseen[@]}"; do [[ $prior == $inlineid ]] && return 1; done
        inlineseen+=( "$inlineid" )
        inlinekey=0; (( ${#KEY_SEGMENTS} == 1 )) && [[ ${KEY_SEGMENTS[1]} == name ]] && inlinekey=1
        hws; [[ ${T[P]} == '=' ]] || return 1; (( P++ )); hws
        [[ ${T[P]} != $'\n' && ${T[P]} != $'\r' && ${T[P]} != '#' ]] || return 1
        parse_value || return 1
        childtype=$VTYPE; childstr=$VSTRING; hws
        if (( inlinekey )); then
          (( inlinecount++ )); inlineval=$childstr; inlinetype=$childtype
        fi
        if [[ ${T[P]} == '}' ]]; then (( P++ )); break; fi
        [[ ${T[P]} == ',' ]] || return 1; (( P++ )); hws
        [[ ${T[P]} != $'\n' && ${T[P]} != $'\r' && ${T[P]} != '#' ]] || return 1
        [[ ${T[P]} == '}' ]] && return 1
      done
      VTYPE=inline; INLINE_COUNT=$inlinecount; INLINE_NAME=$inlineval; INLINE_TYPE=$inlinetype; return 0;;
    *)
      atom=''
      while (( P <= N )); do
        peek
        if [[ $C == ' ' && $atom =~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' && ${T[P+1]} == [0-9] ]]; then
          atom+=$C; (( P++ )); continue
        fi
        [[ $C == ' ' || $C == $'\t' || $C == $'\r' || $C == $'\n' || $C == ',' || $C == ']' || $C == '}' || $C == '#' ]] && break
        atom+=$C; (( P++ ))
      done
      [[ -n $atom ]] || return 1
      if [[ $atom == true || $atom == false || $atom == inf || $atom == +inf || $atom == -inf || $atom == nan || $atom == +nan || $atom == -nan ]]; then :
      elif [[ $atom =~ '^[+-]?(0|[1-9](_?[0-9])*)$' ]]; then :
      elif [[ $atom =~ '^0x[0-9A-Fa-f](_?[0-9A-Fa-f])*$' || $atom =~ '^0o[0-7](_?[0-7])*$' || $atom =~ '^0b[01](_?[01])*$' ]]; then :
      elif [[ $atom =~ '^[+-]?(0|[1-9](_?[0-9])*)\.[0-9](_?[0-9])*([eE][+-]?[0-9](_?[0-9])*)?$' || $atom =~ '^[+-]?(0|[1-9](_?[0-9])*)[eE][+-]?[0-9](_?[0-9])*$' ]]; then :
      elif [[ $atom =~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' || $atom =~ '^[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]+)?$' || $atom =~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}[Tt ]([0-9]{2}:[0-9]{2}:[0-9]{2})(\.[0-9]+)?([Zz]|[+-][0-9]{2}:[0-9]{2})?$' ]]; then :
      else return 1; fi
      VTYPE=other; return 0;;
  esac
}

parse_document() {
  local start table tableid arraytable keyname typ valname prior fullid is_project_name is_project
  local -a seenkeys seentables currentsegs keysegs joinedsegs
  seenkeys=(); seentables=(); currentsegs=()
  CURRENT=''
  while true; do
    ws; (( P <= N )) || break
    if [[ ${T[P]} == '[' ]]; then
      (( P++ )); arraytable=0
      if [[ ${T[P]} == '[' ]]; then arraytable=1; (( P++ )); fi
      parse_keypath || return 1; table=$KEY_PATH; keysegs=( "${KEY_SEGMENTS[@]}" )
      encode_segments "${keysegs[@]}"; tableid=$ENCODED
      hws
      if (( arraytable )); then
        seenkeys=()
        [[ ${T[P]} == ']' && ${T[P+1]} == ']' ]] || return 1; (( P+=2 ))
      else
        for prior in "${seentables[@]}"; do [[ $prior == $tableid ]] && return 1; done
        for prior in "${seenkeys[@]}"; do [[ $prior == $tableid ]] && return 1; done
        seentables+=( "$tableid" )
        [[ ${T[P]} == ']' ]] || return 1; (( P++ ))
      fi
      end_statement || return 1
      CURRENT=$table; currentsegs=( "${keysegs[@]}" )
      continue
    fi
    parse_keypath || return 1; keyname=$KEY_PATH; keysegs=( "${KEY_SEGMENTS[@]}" )
    hws; [[ ${T[P]} == '=' ]] || return 1; (( P++ )); hws
    [[ ${T[P]} != $'\n' && ${T[P]} != $'\r' && ${T[P]} != '#' ]] || return 1
    parse_value || return 1; typ=$VTYPE; valname=$VSTRING
    joinedsegs=( "${currentsegs[@]}" "${keysegs[@]}" )
    encode_segments "${joinedsegs[@]}"; fullid=$ENCODED
    for prior in "${seenkeys[@]}"; do [[ $prior == $fullid ]] && return 1; done
    for prior in "${seentables[@]}"; do [[ $prior == $fullid ]] && return 1; done
    seenkeys+=( "$fullid" )
    is_project_name=0; is_project=0
    if (( ${#currentsegs} == 0 && ${#keysegs} == 2 )) && [[ ${keysegs[1]} == project && ${keysegs[2]} == name ]]; then is_project_name=1
    elif (( ${#currentsegs} == 1 && ${#keysegs} == 1 )) && [[ ${currentsegs[1]} == project && ${keysegs[1]} == name ]]; then is_project_name=1
    fi
    if (( ${#currentsegs} == 0 && ${#keysegs} == 1 )) && [[ ${keysegs[1]} == project ]]; then is_project=1; fi
    if (( is_project_name )); then
      (( NAME_COUNT++ )); (( NAME_COUNT == 1 )) || return 1
      [[ $typ == string && -n $valname ]] || return 1
      NAME=$valname
    elif (( is_project )) && [[ $typ == inline ]]; then
      (( INLINE_COUNT == 1 && INLINE_TYPE == string && ${#INLINE_NAME} > 0 )) || return 1
      (( NAME_COUNT++ )); (( NAME_COUNT == 1 )) || return 1
      NAME=$INLINE_NAME
    fi
    end_statement || return 1
  done
  (( NAME_COUNT == 1 ))
}

# Find only regular files whose basename is exactly pyproject.toml. D includes
# hidden entries and ** traverses hidden directories; no symlink is followed.
files=( "$root"/src/**/pyproject.toml(D.) )
names=()
for file in "${files[@]}"; do
  [[ -f "$file" && ! -L "$file" ]] || fail "not a regular file: $file"
  iconv -f UTF-8 -t UTF-8 "$file" > /dev/null 2>/dev/null
  rc=$?; (( rc == 0 )) || fail "invalid UTF-8: $file"
  # read -d '' preserves every byte except NUL; TOML forbids literal NUL.
  T=''
  IFS= read -r -d '' T < "$file"
  rc=$?
  # A NUL delimiter means the source contains a byte forbidden by TOML.
  (( rc != 0 )) || fail "NUL byte in TOML: $file"
  P=1; N=${#T}; BAD=0; NAME=''; NAME_COUNT=0
  parse_document || fail "invalid TOML or missing/nonempty project.name: $file"
  names+=( "$NAME" )
done

# Build fixed-width Unicode-scalar sort keys, preserving input duplicates.
sorted=(); sortkeys=()
for value in "${names[@]}"; do
  sortkey=''
  for (( charidx=1; charidx<=${#value}; charidx++ )); do
    char=${value[charidx]}
    if [[ $char == $'\U000F0000' ]]; then
      code=0
      printf -v code '%07d' "$code"
    elif [[ $char == $'\U000F0001' ]]; then
      if [[ ${value[charidx+1]} == $'\U000F0000' ]]; then code=983040
      elif [[ ${value[charidx+1]} == $'\U000F0001' ]]; then code=983041
      else fail 'internal string encoding error'
      fi
      (( charidx++ )); printf -v code '%07d' "$code"
    else
      printf -v code '%07d' "'$char"
    fi
    sortkey+=$code
  done
  sorted+=( "$value" ); sortkeys+=( "$sortkey" )
  idx=${#sorted}
  while (( idx > 1 )) && [[ $sortkeys[idx] < $sortkeys[idx-1] ]]; do
    swap=${sorted[idx]}; sorted[idx]=${sorted[idx-1]}; sorted[idx-1]=$swap
    swap=${sortkeys[idx]}; sortkeys[idx]=${sortkeys[idx-1]}; sortkeys[idx-1]=$swap
    (( idx-- ))
  done
done

json_quote() {
  local s=$1 out='' ch hex i
  for (( i=1; i<=${#s}; i++ )); do
    ch=${s[i]}
    if [[ $ch == $'\U000F0000' ]]; then
      out+=$'\x5c'; out+='u0000'; continue
    elif [[ $ch == $'\U000F0001' ]]; then
      if [[ ${s[i+1]} == $'\U000F0000' ]]; then out+=$'\U000F0000'
      elif [[ ${s[i+1]} == $'\U000F0001' ]]; then out+=$'\U000F0001'
      else fail 'internal string encoding error'
      fi
      (( i++ )); continue
    fi
    case $ch in
      '"') out+=$'\\'; out+='"';;
      $'\x5c') out+=$'\x5c'; out+=$'\x5c';;
      $'\b') out+=$'\x5c'; out+='b';; $'\t') out+=$'\x5c'; out+='t';;
      $'\n') out+=$'\x5c'; out+='n';; $'\f') out+=$'\x5c'; out+='f';; $'\r') out+=$'\x5c'; out+='r';;
      *)
        if [[ $ch == [[:cntrl:]] ]]; then printf -v hex '%02x' "'${ch}"; out+="\\u00$hex"
        else out+=$ch
        fi;;
    esac
  done
  REPLY="\"$out\""
}
output='['
first=1
for value in "${sorted[@]}"; do
  json_quote "$value"
  (( first )) || output+=','
  output+=$REPLY; first=0
done
output+=$'\n]\n'

# Create the replacement only after every input passed validation.
tmp=$(mktemp "$root/.names.json.XXXXXX") || fail 'cannot create output temporary file'
trap 'cleanup_temp' EXIT
trap 'cleanup_temp; exit 1' HUP INT TERM
printf '%s' "$output" > "$tmp"
rc=$?
if (( rc != 0 )); then
  rm -f "$tmp"; cleanup_rc=$?
  (( cleanup_rc == 0 )) || print -u2 -r -- 'could not remove temporary output file'
  fail 'cannot write names.json'
fi
mv -f "$tmp" "$root/names.json"
rc=$?
if (( rc != 0 )); then
  rm -f "$tmp"; cleanup_rc=$?
  (( cleanup_rc == 0 )) || print -u2 -r -- 'could not remove temporary output file'
  fail 'cannot replace names.json'
fi
tmp=''
trap - EXIT HUP INT TERM
exit 0
