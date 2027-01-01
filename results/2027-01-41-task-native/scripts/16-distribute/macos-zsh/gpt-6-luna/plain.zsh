#!/bin/zsh -f

emulate -LR zsh
setopt multibyte

fail() {
  print -ru2 -- "solution.zsh: $1"
  exit 1
}

# The parser keeps a one-based character cursor in JPOS and rejects all
# malformed JSON, not merely malformed values of the fields we use.
j_ws() {
  local ch
  while (( JPOS <= JLEN )); do
    ch=${J[$JPOS]}
    case $ch in
      ' '|$'\t'|$'\r'|$'\n') (( JPOS++ )) ;;
      *) return 0 ;;
    esac
  done
  return 0
}

j_hex4() {
  local h='' ch n
  local i
  for (( i = 0; i < 4; ++i )); do
    (( JPOS <= JLEN )) || return 1
    ch=${J[$JPOS]}
    case $ch in
      [0-9]|[a-f]|[A-F]) h+=$ch ;;
      *) return 1 ;;
    esac
    (( JPOS++ ))
  done
  JHEX=$(( 16#$h ))
  return 0
}

j_string() {
  local ch esc cp low
  (( JPOS <= JLEN )) && [[ ${J[$JPOS]} == '"' ]] || return 1
  (( JPOS++ ))
  JSTR=''
  JSTR_OTHER=0
  while (( JPOS <= JLEN )); do
    ch=${J[$JPOS]}
    (( JPOS++ ))
    if [[ $ch == '"' ]]; then
      return 0
    fi
    if [[ $ch == \\ ]]; then
      (( JPOS <= JLEN )) || return 1
      esc=${J[$JPOS]}
      (( JPOS++ ))
      case $esc in
        '"'|\\|/) JSTR_OTHER=1 ;;
        b|f|n|r|t) JSTR_OTHER=1 ;;
        u)
          j_hex4 || return 1
          cp=$JHEX
          if (( cp >= 55296 && cp <= 56319 )); then
            (( JPOS + 5 <= JLEN )) || return 1
            [[ ${J[$JPOS]} == \\ && ${J[$((JPOS + 1))]} == u ]] || return 1
            (( JPOS += 2 ))
            j_hex4 || return 1
            low=$JHEX
            (( low >= 56320 && low <= 57343 )) || return 1
            JSTR_OTHER=1
          elif (( cp >= 56320 && cp <= 57343 )); then
            return 1
          elif (( cp < 128 )); then
            if (( cp >= 65 && cp <= 90 || cp >= 97 && cp <= 122 )); then
              printf -v ch '%b' "\\x$(printf '%02x' $cp)"
              JSTR+=$ch
            else
              JSTR_OTHER=1
            fi
          else
            JSTR_OTHER=1
          fi
          ;;
        *) return 1 ;;
      esac
    else
      [[ $ch == [[:cntrl:]] ]] && return 1
      case $ch in
        [A-Za-z]) JSTR+=$ch ;;
        *) JSTR_OTHER=1 ;;
      esac
    fi
  done
  return 1
}

j_number() {
  local ch
  if (( JPOS <= JLEN )) && [[ ${J[$JPOS]} == '-' ]]; then
    (( JPOS++ ))
  fi
  (( JPOS <= JLEN )) || return 1
  ch=${J[$JPOS]}
  if [[ $ch == 0 ]]; then
    (( JPOS++ ))
    if (( JPOS <= JLEN )) && [[ ${J[$JPOS]} == [0-9] ]]; then
      return 1
    fi
  elif [[ $ch == [1-9] ]]; then
    (( JPOS++ ))
    while (( JPOS <= JLEN )) && [[ ${J[$JPOS]} == [0-9] ]]; do (( JPOS++ )); done
  else
    return 1
  fi
  if (( JPOS <= JLEN )) && [[ ${J[$JPOS]} == '.' ]]; then
    (( JPOS++ ))
    (( JPOS <= JLEN )) && [[ ${J[$JPOS]} == [0-9] ]] || return 1
    while (( JPOS <= JLEN )) && [[ ${J[$JPOS]} == [0-9] ]]; do (( JPOS++ )); done
  fi
  if (( JPOS <= JLEN )) && [[ ${J[$JPOS]} == [eE] ]]; then
    (( JPOS++ ))
    if (( JPOS <= JLEN )) && [[ ${J[$JPOS]} == [+-] ]]; then (( JPOS++ )); fi
    (( JPOS <= JLEN )) && [[ ${J[$JPOS]} == [0-9] ]] || return 1
    while (( JPOS <= JLEN )) && [[ ${J[$JPOS]} == [0-9] ]]; do (( JPOS++ )); done
  fi
  return 0
}

j_array() {
  (( JPOS++ ))
  j_ws
  if (( JPOS <= JLEN )) && [[ ${J[$JPOS]} == ']' ]]; then
    (( JPOS++ ))
    return 0
  fi
  while true; do
    j_value || return 1
    j_ws
    (( JPOS <= JLEN )) || return 1
    case ${J[$JPOS]} in
      ',') (( JPOS++ )); j_ws ;;
      ']') (( JPOS++ )); return 0 ;;
      *) return 1 ;;
    esac
  done
}

j_object() {
  local key
  (( JPOS++ ))
  j_ws
  if (( JPOS <= JLEN )) && [[ ${J[$JPOS]} == '}' ]]; then
    (( JPOS++ ))
    return 0
  fi
  while true; do
    j_string || return 1
    key=$JSTR
    j_ws
    (( JPOS <= JLEN )) && [[ ${J[$JPOS]} == ':' ]] || return 1
    (( JPOS++ ))
    j_ws
    j_value || return 1
    j_ws
    (( JPOS <= JLEN )) || return 1
    case ${J[$JPOS]} in
      ',') (( JPOS++ )); j_ws ;;
      '}') (( JPOS++ )); return 0 ;;
      *) return 1 ;;
    esac
  done
}

j_value() {
  local ch
  j_ws
  (( JPOS <= JLEN )) || return 1
  ch=${J[$JPOS]}
  case $ch in
    '"')
      j_string || return 1
      J_RESULT_KIND=other
      ;;
    '{')
      j_object || return 1
      J_RESULT_KIND=other
      ;;
    '[')
      j_array || return 1
      J_RESULT_KIND=other
      ;;
    t)
      (( JPOS + 3 <= JLEN )) && [[ ${J[$JPOS,$((JPOS + 3))]} == true ]] || return 1
      (( JPOS += 4 ))
      J_RESULT_KIND=bool
      J_RESULT_BOOL=true
      ;;
    f)
      (( JPOS + 4 <= JLEN )) && [[ ${J[$JPOS,$((JPOS + 4))]} == false ]] || return 1
      (( JPOS += 5 ))
      J_RESULT_KIND=bool
      J_RESULT_BOOL=false
      ;;
    n)
      (( JPOS + 3 <= JLEN )) && [[ ${J[$JPOS,$((JPOS + 3))]} == null ]] || return 1
      (( JPOS += 4 ))
      J_RESULT_KIND=other
      ;;
    '-'|[0-9])
      j_number || return 1
      J_RESULT_KIND=other
      ;;
    *) return 1 ;;
  esac
  return 0
}

parse_flag_json() {
  local wanted=$1 key key_other found=0
  JPOS=1
  JLEN=${#J}
  j_ws
  (( JPOS <= JLEN )) && [[ ${J[$JPOS]} == '{' ]] || return 1
  (( JPOS++ ))
  j_ws
  if (( JPOS <= JLEN )) && [[ ${J[$JPOS]} == '}' ]]; then
    (( JPOS++ ))
  else
    while true; do
      j_string || return 1
      key=$JSTR
      key_other=$JSTR_OTHER
      j_ws
      (( JPOS <= JLEN )) && [[ ${J[$JPOS]} == ':' ]] || return 1
      (( JPOS++ ))
      j_ws
      j_value || return 1
      if (( key_other == 0 )) && [[ $key == $wanted ]]; then
        (( found == 0 )) || return 1
        [[ $J_RESULT_KIND == bool ]] || return 1
        FLAG_VALUE=$J_RESULT_BOOL
        found=1
      fi
      j_ws
      (( JPOS <= JLEN )) || return 1
      case ${J[$JPOS]} in
        ',') (( JPOS++ )); j_ws ;;
        '}') (( JPOS++ )); break ;;
        *) return 1 ;;
      esac
    done
  fi
  j_ws
  (( JPOS > JLEN && found == 1 )) || return 1
  return 0
}

read_json() {
  local json_path=$1 read_status
  if iconv -f UTF-8 -t UTF-8 "$json_path" >/dev/null 2>&1; then
    :
  else
    return 1
  fi
  J=''
  IFS= read -r -d '' J < "$json_path"
  read_status=$?
  # EOF without a NUL is the expected status. A NUL is not valid JSON.
  (( read_status == 1 )) || return 1
  return 0
}

cleanup_outputs() {
  local cleanup_status
  rm -f "$target_art" "$target_index"
  cleanup_status=$?
  (( cleanup_status == 0 )) || print -ru2 -- 'solution.zsh: cleanup failed'
  return 0
}

(( $# >= 1 )) || fail 'missing ROOT argument'
root=$1
[[ -n $root ]] || fail 'ROOT must not be empty'
if [[ $root != /* ]]; then
  root="$PWD/$root"
fi
[[ -d $root && ! -L $root ]] || fail 'ROOT must be an existing directory'

release="$root/release.json"
[[ -f $release && ! -L $release ]] || fail 'release.json must be a regular file'
read_json "$release" || fail 'cannot read valid release.json'
parse_flag_json publish || fail 'release.json must be a JSON object with boolean publish'
[[ $FLAG_VALUE == true ]] || exit 0

approval="$root/approval.json"
[[ -f $approval && ! -L $approval ]] || fail 'approval.json must be a regular file'
read_json "$approval" || fail 'cannot read valid approval.json'
parse_flag_json signed || fail 'approval.json must be a JSON object with boolean signed'
[[ $FLAG_VALUE == true ]] || fail 'approval is not signed'

bundle="$root/bundle"
shelf="$root/shelf"
[[ -d $bundle && ! -L $bundle ]] || fail 'bundle must be an existing directory'
[[ -d $shelf && ! -L $shelf ]] || fail 'shelf must be an existing directory'
source_art="$bundle/cover art.bin"
source_index="$bundle/index.txt"
target_art="$shelf/cover art.bin"
target_index="$shelf/index.txt"
[[ -f $source_art && ! -L $source_art ]] || fail 'bundle/cover art.bin must be a regular file'
[[ -f $source_index && ! -L $source_index ]] || fail 'bundle/index.txt must be a regular file'
[[ ! -e $target_art && ! -L $target_art ]] || fail 'shelf/cover art.bin already exists'
[[ ! -e $target_index && ! -L $target_index ]] || fail 'shelf/index.txt already exists'

# Both targets were confirmed absent. If either copy or verification fails,
# remove any output created by this run so the shelf remains unchanged.
if cp "$source_art" "$target_art"; then
  :
else
  cleanup_outputs
  fail 'could not copy cover art.bin'
fi
if cmp -s "$source_art" "$target_art"; then
  :
else
  cleanup_outputs
  fail 'cover art.bin byte verification failed'
fi
if cp "$source_index" "$target_index"; then
  :
else
  cleanup_outputs
  fail 'could not copy index.txt'
fi
if cmp -s "$source_index" "$target_index"; then
  :
else
  cleanup_outputs
  fail 'index.txt byte verification failed'
fi
exit 0
