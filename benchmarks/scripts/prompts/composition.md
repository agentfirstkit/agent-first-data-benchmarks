afdata is installed. Bash controls decisions, loops, arrays and exit status.
Compose several calls when needed. Use these exact command forms. Do not
invent verbs or flags. The first argument is "$1", the root directory.

- Read one JSON value with value=$(afdata raw read "$file" /field) || exit 2
  JSON strings keep their double quotes. Compare with e.g. '"blue"'.
  afdata get emits an event with the value at /result/value. Never parse JSON with shell text utilities.
- For a required true boolean use afdata assert true "$file" /field || exit 2
- For a conditional boolean use all three exits. Under set -e use if:
  if afdata test true "$file" /field; then
      : # true
  else
      rc=$?
      case $rc in
          1) : ;; # valid false
          *) exit "$rc" ;; # missing, malformed, or wrong type
      esac
  fi
  Never turn an error into false. Avoid ! when capturing the original status.
- Replace an existing string in place, preserving surrounding bytes:
  afdata set "$file" /field --require-type string --text blue || exit 2
  For an exact old value replace --require-type string with --expect-json '"red"'.
  For multiple files finish validation before the first write. Save pending
  paths in a Bash array. Separate calls do not roll back earlier writes.
- Build an array with afdata raw collect --directory "$dir" --suffix .json
  followed by any of these options in the same command:
  --require /field --type boolean (validate all before filtering)
  --where /field --equals-json true (filter)
  --select /label --nonempty (require a nonempty string even on filtered rows)
  --sort --unique (sort and deduplicate)
  --output-file "$out" (publish only after success).
  This scans direct files only. Propagate failure.
