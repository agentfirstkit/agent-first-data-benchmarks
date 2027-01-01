#!/bin/bash

# Change only jobs.test.strategy.matrix.retry in ROOT/build.yaml.
set -u

if (( $# < 1 )); then
    exit 2
fi
root=$1
if [[ -z $root ]]; then
    exit 1
fi
if [[ $root != /* ]]; then
    root=./$root
fi
file=$root/build.yaml
if [[ ! -d $root || -L $root || ! -f $file || -L $file ]]; then
    exit 1
fi

# Enforce the stated block-mapping subset before asking afdata to interpret it.
# In particular, accept only plain simple keys and reject duplicate keys,
# indentation tabs, non-mapping syntax, aliases, and block scalars.
declare -A seen=()
declare -a level_indent=(0) level_map=(0) level_path=('')
next_map=1
pending=0
pending_map=0
pending_path=''
line_number=0

while IFS= read -r line || [[ -n $line ]]; do
    ((line_number += 1))
    parsed=$line
    if [[ $parsed == *$'\r' ]]; then
        parsed=${parsed%$'\r'}
    fi
    if [[ $parsed == *$'\r'* || $parsed == *$'\t'* ]]; then
        exit 1
    fi

    # Blank lines and comment-only lines do not end a possible nested block.
    comment_check=$parsed
    while [[ $comment_check == ' '* ]]; do comment_check=${comment_check# }; done
    if [[ -z $comment_check || $comment_check == \#* ]]; then
        continue
    fi

    indent=${parsed%%[^ ]*}
    indent_count=${#indent}
    content=${parsed:indent_count}
    top=$((${#level_indent[@]} - 1))
    if (( indent_count > level_indent[top] )); then
        if (( pending != 1 )); then
            exit 1
        fi
        level_indent+=("$indent_count")
        level_map+=("$pending_map")
        level_path+=("$pending_path")
        top=$((${#level_indent[@]} - 1))
        pending=0
    elif (( indent_count < level_indent[top] )); then
        while (( top > 0 && indent_count < level_indent[top] )); do
            unset 'level_indent[top]' 'level_map[top]' 'level_path[top]'
            top=$((${#level_indent[@]} - 1))
        done
        if (( indent_count != level_indent[top] )); then
            exit 1
        fi
        pending=0
    else
        pending=0
    fi

    if [[ $content =~ ^([A-Za-z0-9_.-]+):([ ]+(.*))?$ ]]; then
        key=${BASH_REMATCH[1]}
        has_rest=${BASH_REMATCH[2]+yes}
        if [[ -n ${has_rest:-} ]]; then
            value=${BASH_REMATCH[3]}
        else
            value=''
        fi
    else
        exit 1
    fi

    parent=${level_map[top]}
    sig=$parent:$key
    if [[ ${seen[$sig]+present} ]]; then
        exit 1
    fi
    seen[$sig]=1

    current_path=${level_path[top]}/$key
    # Remove comments only for recognizing an empty block value or a scalar
    # indicator; a comment may begin immediately after the separator.
    if [[ $value == \#* ]]; then
        no_comment=''
    else
        no_comment=${value%%[[:space:]]#*}
    fi
    trimmed=$no_comment
    while [[ $trimmed == ' '* ]]; do trimmed=${trimmed# }; done
    while [[ $trimmed == *' ' ]]; do trimmed=${trimmed% }; done

    if [[ -n $trimmed ]]; then
        first=${trimmed:0:1}
        case $first in
            '|'|'>'|'&'|'*'|'!'|'['|'{') exit 1 ;;
        esac
        if [[ $current_path == /jobs/test/strategy/matrix/retry ]]; then
            target_seen=1
        fi
        pending=0
    else
        pending=1
        pending_map=$next_map
        pending_path=$current_path
        ((next_map += 1))
        if [[ $current_path == /jobs/test/strategy/matrix/retry ]]; then
            # The target must be a scalar, never an empty/null mapping node.
            exit 1
        fi
    fi
done < "$file"

if [[ ${target_seen:-} != 1 ]]; then
    exit 1
fi

# afdata supplies the YAML parse and typed-value checks; equality distinguishes
# integer 2 from strings, booleans, and floating-point 2.0.
path=/jobs/test/strategy/matrix/retry
old=$(afdata read "$file" "$path" --raw --require-type integer)
status=$?
if (( status != 0 )); then
    exit "$status"
fi
if [[ $old != 2 ]]; then
    exit 1
fi
same=$(afdata bool equals "$file" "$path" --equals-json 2 --raw)
status=$?
if (( status != 0 )); then
    exit "$status"
fi
if [[ $same != true ]]; then
    exit 1
fi

afdata set "$file" "$path" --json 3 --input-format yaml \
    --require-type integer --expect "$path" --equals-json 2
status=$?
if (( status != 0 )); then
    exit "$status"
fi
exit 0
