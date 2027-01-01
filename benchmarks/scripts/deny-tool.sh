#!/bin/bash
# Installed only by the isolated Bash runner. Never forward caller arguments.
[[ ${AFDATA_JOB_PID:-} =~ ^[1-9][0-9]+$ && $AFDATA_JOB_PID != 1 ]] || exit 126
"${0%/*}/afdata" emit error shell_command_not_allowed "Command disabled" \
    --field command_name --text="${0##*/}" --output json --output-to stderr 2>&9
kill -KILL -- "-$AFDATA_JOB_PID"
exit 126
