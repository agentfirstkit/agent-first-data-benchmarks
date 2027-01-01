# Linux Bash script; invoke as: /bin/bash solution.sh ROOT

if (( $# < 1 )); then
    exit 1
fi

root=$1
case $root in
    /*) ;;
    *) root=./$root ;;
esac
queue=$root/queue.json
loads=$root/loads.json

closed=$(afdata bool equals "$queue" /state --equals-text closed --raw) || exit 1
if [[ $closed == true ]]; then
    exit 0
fi

is_open=$(afdata bool equals "$queue" /state --equals-text open --raw) || exit 1
if [[ $is_open == true ]]; then
    old_state=open
else
    is_full=$(afdata bool equals "$queue" /state --equals-text full --raw) || exit 1
    if [[ $is_full == true ]]; then
        old_state=full
    else
        exit 1
    fi
fi

left=$(afdata read "$loads" /left --raw --require-type integer) || exit 1
right=$(afdata read "$loads" /right --raw --require-type integer) || exit 1
limit=$(afdata read "$loads" /limit --raw --require-type integer) || exit 1

valid_range() {
    case $1 in
        ''|*[!0-9]*) return 1 ;;
    esac
    ((${#1} <= 4)) || return 1
    ((10#$1 <= 9999))
}

valid_range "$left" || exit 1
valid_range "$right" || exit 1
valid_range "$limit" || exit 1

left_num=$((10#$left))
right_num=$((10#$right))
limit_num=$((10#$limit))
if (( left_num + right_num >= limit_num )); then
    new_state=full
else
    new_state=open
fi

afdata set "$queue" /state --text "$new_state" --expect /state --equals-text "$old_state" --require-existing --require-type string || exit 1
