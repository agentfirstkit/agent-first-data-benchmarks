# Guarded Bash

Return the shortest complete script. Use one direct afdata command when
it covers the work. The runner binds "$1" to ROOT, "$2" to the next
argument and so on. Pass a literal replacement with --old="$2" --new="$3".
A command already checks its inputs, returns nonzero on failure and
publishes only after validation. No extra validation code is needed.

Only direct afdata commands are allowed. No argument checks, external
tools, shell tests, exit, echo, redirects, command substitutions, temporary
files, loops or functions. Do not wrap the answer in shell run. Do not
add a shebang or comments. Use one line per command. The runner stops on
failure. These independent examples show the available operations.

- Ensure an existing boolean is false. Repeating this succeeds. A missing
  field or a different type fails. Unrelated bytes are preserved.

    afdata set "$1/app.json" /debug --require-type boolean --json false

- For a one-time transition only, require an exact old value.

    afdata set "$1/app.json" /ready --expect-json false --json true

- Replace one literal occurrence in UTF-8. Check count before writing.

    afdata text replace "$1/guide.md" --old="$2" --new="$3" --count 1

- List regular files including hidden entries. Relative paths are sorted.
  Missing directories fail. An empty directory yields a JSON array [].

    afdata file list "$1/src" --recursive --suffix .rs --relative --output-file "$1/list.json"

- Process protocol JSON Lines. The reader checks one successful terminal
  result and EOF, discards diagnostics and rejects errors. Expand each
  data.records, validate every id before filtering, then save a JSON array.
  --require-count counts output rows only. Omit it unless a row count is required.

    afdata collect --from-events "$1/input.jsonl" --items /records --where /ok --equals-json true --select /id --nonempty --unique --sort --output-file "$1/ids.json"
