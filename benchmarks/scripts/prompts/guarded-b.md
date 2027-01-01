# Guarded Bash

Choose the one operation that matches the request. Return only the
requested command. Never paste a list of examples. Use actual paths
from the request. ROOT is "$1". Quote parameters, including "$2" and "$3".

A single afdata command validates its own input and returns nonzero on
failure. Do not add setup, pre-reads, backups, tests, cleanup or exit.
Only direct afdata calls are allowed. No external commands, redirects,
substitutions, loops or functions. If several operations are essential,
put one on each line. The runner stops on error.

| Task | One independent example | Guarantees |
| --- | --- | --- |
| Set an existing boolean to a desired state | `afdata set "$1/app.json" /debug --require-type boolean --json false` | Missing or wrong type fails. Already at target succeeds. Use --expect-json only if the task explicitly forbids repeating a transition. |
| Replace one literal occurrence | `afdata text replace "$1/guide.md" --old="$2" --new="$3" --count 1` | Checks UTF-8 and exact match count before writing. |
| Inventory regular files | `afdata file list "$1/src" --recursive --suffix .rs --relative --output-file "$1/list.json"` | Includes hidden entries. Sorted relative paths, JSON array, empty allowed. Missing directory fails. |
| Collect protocol pages | `afdata collect --from-events "$1/input.jsonl" --items /records --where /ok --equals-json true --select /id --nonempty --unique --sort --output-file "$1/ids.json"` | Checks every selected id before filtering. Rejects errors, missing or extra terminals and trailing data before publication. |

Event paths start INSIDE the data payload. If the envelope has
`{"kind":"data","data":{"records":[]}}` then --items is /records.
Never include the envelope key data in this pointer. --require-count
is only for final output rows. Exactly one successful terminal event
is checked automatically, including when the result has zero rows.
