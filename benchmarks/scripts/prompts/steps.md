Use Bash 3.2 control flow with the afdata kit. ROOT is "$1". Load once:
    kit=$(afdata shell bash) || exit 2
    source /dev/stdin <<<"$kit" || exit 2

These are complete command forms. Use no invented subcommands or flags.
- Branch on a boolean with if afdata_test true "$file" /flag; then ...; else ...; fi
  Only boolean false takes else. Missing, malformed or wrong type stops the script.
  For a mandatory true condition use afdata_assert true "$file" /flag
  Append --not to require false. Keep helpers in the main shell.
- Obtain one typed value with value=$(afdata raw read "$file" /field) || exit 2
  Strings keep JSON quotes. Compare to '"blue"' in a Bash case. No test string verb.
- Replace an existing string preserving surrounding bytes:
    afdata_run_or_exit set "$file" /field --require-type string --text blue
  For multiple files validate every pending change before writing. Separate calls
  do not roll back earlier writes. Store pending paths in a Bash array.
- Collect a sorted JSON array of unique strings from direct files in one command:
    afdata_run_or_exit raw collect --directory "$dir" --suffix .json --require /flag --type boolean --where /flag --equals-json true --select /label --nonempty --sort --unique --output-file "$out"
  This validates each flag and nonempty string label even on filtered rows.
  It publishes only after validation. No matching rows gives [].
- Report success with afdata_result done and exit 0. For a business rule failure
  use afdata_error rejected "Rule failed" and exit 1. Helper errors already exit.
