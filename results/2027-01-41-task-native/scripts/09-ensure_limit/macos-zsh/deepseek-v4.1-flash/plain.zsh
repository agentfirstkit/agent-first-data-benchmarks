#!/bin/zsh -f
emulate -L zsh
IFS=$' \t\n'

die() {
  print -ru2 -- "error: $1"
  exit 1
}

# Parser state (global to the recursive-descent functions below).
typeset -a B
typeset -i N I VAL_START VAL_END
typeset -i SEEN_LIMITS SEEN_WORKERS TARGET_FOUND TARGET_IS_12
typeset -i TARGET_START TARGET_END LAST_NUM_INT HEXVAL
typeset LAST_TYPE PARSED_STRING

skip_ws() {
  local c
  while (( I <= N )); do
    c=${B[I]}
    if (( c == 32 || c == 9 || c == 10 || c == 13 )); then
      I=$((I + 1))
    else
      break
    fi
  done
}

hex_digit() {
  local c=$1
  if (( c >= 48 && c <= 57 )); then
    HEXVAL=$((c - 48))
  elif (( c >= 65 && c <= 70 )); then
    HEXVAL=$((c - 55))
  elif (( c >= 97 && c <= 102 )); then
    HEXVAL=$((c - 87))
  else
    die "malformed JSON string escape"
  fi
}

parse_string() {
  local decode=$1
  local dec=""
  local c e code len b2 b3 b4 idx
  local ALPHABET='abcdefghijklmnopqrstuvwxyz'

  # Caller guarantees B[I] is the opening quote.
  I=$((I + 1))
  while (( I <= N )); do
    c=${B[I]}
    if (( c == 34 )); then
      I=$((I + 1))
      PARSED_STRING=$dec
      return
    fi
    if (( c < 32 )); then
      die "malformed JSON string"
    fi
    if (( c == 92 )); then
      I=$((I + 1))
      if (( I > N )); then
        die "malformed JSON string escape"
      fi
      e=${B[I]}
      if (( e == 34 || e == 92 || e == 47 || e == 98 || e == 102 || e == 110 || e == 114 || e == 116 )); then
        if (( decode )); then
          dec+='~'
        fi
        I=$((I + 1))
      elif (( e == 117 )); then
        I=$((I + 1))
        if (( I + 3 > N )); then
          die "malformed JSON unicode escape"
        fi
        code=0
        for (( idx = 0; idx < 4; idx++ )); do
          hex_digit "${B[I]}"
          code=$((code * 16 + HEXVAL))
          I=$((I + 1))
        done
        if (( decode )); then
          if (( code >= 97 && code <= 122 )); then
            dec+=${ALPHABET:$((code - 97)):1}
          else
            dec+='~'
          fi
        fi
      else
        die "malformed JSON string escape"
      fi
      continue
    fi

    if (( c >= 128 )); then
      if (( c >= 194 && c <= 223 )); then
        len=2
      elif (( c >= 224 && c <= 239 )); then
        len=3
      elif (( c >= 240 && c <= 244 )); then
        len=4
      else
        die "malformed UTF-8 in JSON string"
      fi
      if (( I + len - 1 > N )); then
        die "malformed UTF-8 in JSON string"
      fi
      b2=${B[I + 1]}
      if (( len == 2 )); then
        if (( b2 < 128 || b2 > 191 )); then
          die "malformed UTF-8 in JSON string"
        fi
      elif (( len == 3 )); then
        b3=${B[I + 2]}
        if (( b3 < 128 || b3 > 191 )); then
          die "malformed UTF-8 in JSON string"
        fi
        if (( c == 224 )); then
          if (( b2 < 160 || b2 > 191 )); then
            die "malformed UTF-8 in JSON string"
          fi
        elif (( c == 237 )); then
          if (( b2 < 128 || b2 > 159 )); then
            die "malformed UTF-8 in JSON string"
          fi
        else
          if (( b2 < 128 || b2 > 191 )); then
            die "malformed UTF-8 in JSON string"
          fi
        fi
      else
        b3=${B[I + 2]}
        b4=${B[I + 3]}
        if (( b3 < 128 || b3 > 191 || b4 < 128 || b4 > 191 )); then
          die "malformed UTF-8 in JSON string"
        fi
        if (( c == 240 )); then
          if (( b2 < 144 || b2 > 191 )); then
            die "malformed UTF-8 in JSON string"
          fi
        elif (( c == 244 )); then
          if (( b2 < 128 || b2 > 143 )); then
            die "malformed UTF-8 in JSON string"
          fi
        else
          if (( b2 < 128 || b2 > 191 )); then
            die "malformed UTF-8 in JSON string"
          fi
        fi
      fi
      I=$((I + len))
      if (( decode )); then
        dec+='~'
      fi
      continue
    fi

    # Ordinary ASCII byte other than quote, backslash, and controls.
    if (( decode )); then
      if (( c >= 97 && c <= 122 )); then
        dec+=${ALPHABET:$((c - 97)):1}
      else
        dec+='~'
      fi
    fi
    I=$((I + 1))
  done

  die "unterminated JSON string"
}

parse_number() {
  local is_int=1 c
  if (( B[I] == 45 )); then
    I=$((I + 1))
  fi
  if (( I > N )); then
    die "malformed JSON number"
  fi
  c=${B[I]}
  if (( c == 48 )); then
    I=$((I + 1))
  elif (( c >= 49 && c <= 57 )); then
    I=$((I + 1))
    while (( I <= N )); do
      c=${B[I]}
      if (( c >= 48 && c <= 57 )); then
        I=$((I + 1))
      else
        break
      fi
    done
  else
    die "malformed JSON number"
  fi

  if (( I <= N )); then
    c=${B[I]}
    if (( c == 46 )); then
      is_int=0
      I=$((I + 1))
      if (( I > N )); then
        die "malformed JSON number"
      fi
      c=${B[I]}
      if (( c < 48 || c > 57 )); then
        die "malformed JSON number"
      fi
      while (( I <= N )); do
        c=${B[I]}
        if (( c >= 48 && c <= 57 )); then
          I=$((I + 1))
        else
          break
        fi
      done
    fi
  fi

  if (( I <= N )); then
    c=${B[I]}
    if (( c == 101 || c == 69 )); then
      is_int=0
      I=$((I + 1))
      if (( I <= N )); then
        c=${B[I]}
        if (( c == 43 || c == 45 )); then
          I=$((I + 1))
        fi
      fi
      if (( I > N )); then
        die "malformed JSON number"
      fi
      c=${B[I]}
      if (( c < 48 || c > 57 )); then
        die "malformed JSON number"
      fi
      while (( I <= N )); do
        c=${B[I]}
        if (( c >= 48 && c <= 57 )); then
          I=$((I + 1))
        else
          break
        fi
      done
    fi
  fi

  LAST_NUM_INT=$is_int
}

parse_literal() {
  local lit=$1
  if [[ $lit == true ]]; then
    if (( I + 3 > N || B[I] != 116 || B[I + 1] != 114 || B[I + 2] != 117 || B[I + 3] != 101 )); then
      die "malformed JSON literal"
    fi
    I=$((I + 4))
  elif [[ $lit == false ]]; then
    if (( I + 4 > N || B[I] != 102 || B[I + 1] != 97 || B[I + 2] != 108 || B[I + 3] != 115 || B[I + 4] != 101 )); then
      die "malformed JSON literal"
    fi
    I=$((I + 5))
  else
    if (( I + 3 > N || B[I] != 110 || B[I + 1] != 117 || B[I + 2] != 108 || B[I + 3] != 108 )); then
      die "malformed JSON literal"
    fi
    I=$((I + 4))
  fi
}

parse_array() {
  local c
  I=$((I + 1))
  skip_ws
  if (( I <= N )); then
    c=${B[I]}
    if (( c == 93 )); then
      I=$((I + 1))
      return
    fi
  fi
  while true; do
    parse_value normal
    skip_ws
    if (( I > N )); then
      die "malformed JSON array"
    fi
    c=${B[I]}
    if (( c == 44 )); then
      I=$((I + 1))
      skip_ws
      continue
    elif (( c == 93 )); then
      I=$((I + 1))
      return
    else
      die "malformed JSON array"
    fi
  done
}

parse_object() {
  local role=$1
  local key child_role c
  I=$((I + 1))
  skip_ws
  if (( I <= N )); then
    c=${B[I]}
    if (( c == 125 )); then
      I=$((I + 1))
      return
    fi
  fi
  while true; do
    if (( I > N )); then
      die "malformed JSON object"
    fi
    c=${B[I]}
    if (( c != 34 )); then
      die "malformed JSON object key"
    fi
    parse_string 1
    key=$PARSED_STRING
    skip_ws
    if (( I > N )); then
      die "malformed JSON object"
    fi
    c=${B[I]}
    if (( c != 58 )); then
      die "malformed JSON object"
    fi
    I=$((I + 1))

    child_role=normal
    if [[ $role == root && $key == limits ]]; then
      if (( SEEN_LIMITS )); then
        die "duplicate limits key"
      fi
      SEEN_LIMITS=1
      child_role=limits
    elif [[ $role == limits && $key == workers ]]; then
      if (( SEEN_WORKERS )); then
        die "duplicate workers key"
      fi
      SEEN_WORKERS=1
      child_role=workers_target
    fi

    if [[ $child_role == workers_target ]]; then
      parse_value normal
      if [[ $LAST_TYPE != number ]] || (( LAST_NUM_INT == 0 )); then
        die "limits.workers must be a JSON integer"
      fi
      TARGET_FOUND=1
      TARGET_START=$VAL_START
      TARGET_END=$VAL_END
      if (( TARGET_END - TARGET_START + 1 == 2 )) && (( B[TARGET_START] == 49 && B[TARGET_START + 1] == 50 )); then
        TARGET_IS_12=1
      else
        TARGET_IS_12=0
      fi
    else
      parse_value "$child_role"
    fi

    skip_ws
    if (( I > N )); then
      die "malformed JSON object"
    fi
    c=${B[I]}
    if (( c == 44 )); then
      I=$((I + 1))
      skip_ws
      continue
    elif (( c == 125 )); then
      I=$((I + 1))
      return
    else
      die "malformed JSON object"
    fi
  done
}

parse_value() {
  local role=$1
  local st c
  skip_ws
  st=$I
  if (( I > N )); then
    die "malformed JSON"
  fi
  c=${B[I]}
  LAST_NUM_INT=0
  if (( c == 123 )); then
    parse_object "$role"
    LAST_TYPE=object
  elif (( c == 91 )); then
    parse_array
    LAST_TYPE=array
  elif (( c == 34 )); then
    parse_string 0
    LAST_TYPE=string
  elif (( c == 116 )); then
    parse_literal true
    LAST_TYPE=bool
  elif (( c == 102 )); then
    parse_literal false
    LAST_TYPE=bool
  elif (( c == 110 )); then
    parse_literal null
    LAST_TYPE=null
  elif (( c == 45 || (c >= 48 && c <= 57) )); then
    parse_number
    LAST_TYPE=number
  else
    die "malformed JSON value"
  fi
  VAL_START=$st
  VAL_END=$((I - 1))
}

if (( $# != 1 )); then
  die "usage: solution.zsh ROOT"
fi
root=$1
if [[ -z $root ]]; then
  die "empty ROOT"
fi
if [[ -L $root ]]; then
  die "ROOT must not be a symbolic link"
fi
if [[ ! -d $root ]]; then
  die "ROOT is not a directory"
fi
file="$root/engine.json"
if [[ -L $file ]]; then
  die "engine.json must not be a symbolic link"
fi
if [[ ! -f $file ]]; then
  die "missing engine.json"
fi
if [[ ! -r $file ]]; then
  die "unreadable engine.json"
fi

dump=$(od -An -v -tu1 -- "$file")
od_status=$?
if (( od_status != 0 )); then
  die "failed to read engine.json"
fi
B=(${=dump})
N=${#B}

I=1
VAL_START=0
VAL_END=0
SEEN_LIMITS=0
SEEN_WORKERS=0
TARGET_FOUND=0
TARGET_IS_12=0
TARGET_START=0
TARGET_END=0
LAST_TYPE=""
LAST_NUM_INT=0
PARSED_STRING=""

parse_value root
skip_ws
if (( I <= N )); then
  die "trailing data after JSON value"
fi
if (( SEEN_LIMITS == 0 || SEEN_WORKERS == 0 || TARGET_FOUND == 0 )); then
  die "missing limits.workers"
fi

if (( TARGET_IS_12 == 1 )); then
  exit 0
fi
if [[ ! -w $file ]]; then
  die "engine.json is not writable"
fi

out=""
k=1
while (( k <= N )); do
  if (( k == TARGET_START )); then
    out+='\0061\0062'
    k=$((TARGET_END + 1))
  else
    printf -v oct '%03o' "${B[k]}"
    out+="\\0$oct"
    k=$((k + 1))
  fi
done

printf '%b' "$out" > "$file"
write_status=$?
if (( write_status != 0 )); then
  die "failed to write engine.json"
fi
exit 0
