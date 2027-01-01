# Can one afdata command replace an ordinary script?

## Scope of replacement

| Job | Ordinary tools | Direct operation | Boundary |
| --- | --- | --- | --- |
| Change a typed value at a known path | yq, jq, hand-written parsers | `set` with `--expect-json` or `--require-type` | No general query language |
| Inventory a tree | find, Get-ChildItem | `file list --relative` | Regular files, literal suffix or name filters |
| Stage files into one directory | find and cp, Copy-Item | `file copy --directory` with `--require-count` | Flattens basenames into an existing directory |
| Select and sort document values | jq, ConvertFrom-Json and Sort-Object | `collect` | Typed equality, one selection and optional string sorting |
| Check or replace literal text | grep -F, sed, Select-String | `test contains`, `text replace --count` | Literal matches, not general regular expressions |
| Rename or remove a known path | mv, rm, Move-Item, Remove-Item | `file rename`, `file remove` | Different destination and path protection rules |

Only the first three jobs were measured here. The closed benchmark profile
also admits collect. It excludes deletion, arbitrary subprocesses, shell
pipelines, control flow and other statements. No shell aliases, PATH changes
outside grading or machine-wide restrictions are needed.

## Method

Three models (GPT-6 Luna, Claude Haiku 5.5 and Gemini Helium Medium)
each generated one Bash 3.2 script on macOS and one Windows PowerShell 5.1
script per task and arm. Each script faced twelve synthetic cases. We checked
exit status and the complete resulting tree. One full pass requires all
twelve cases. The control retained the general reliability guidance. Its
prompt omitted afdata and its execution PATH excluded the tool. The two
ordinary afdata arms used the native prompt with adjacent skill snapshots.
The closed arm requested a direct shell command with no intermediate plan.
Each reply was checked before execution, with no model repairs.

1. The YAML edit round combined the typed guard and write in one example
   and distinguished numeric values from strings. Fixtures include quoted
   numbers and booleans.
2. The inventory round clarified sorting, slash normalization and hidden
   files. The new cases exercise Unicode and a path order that changes
   when comparing backslashes instead of slashes.
3. The staging round made destination semantics, collision checks and
   byte verification explicit. Empty files and directories with a matching
   suffix are included.

Each round used the preceding skill as its local comparison. These results
do not constitute a rerun of the final skill on all tasks. The closed arm
changes both the prompt and the admission rule. Its response length also
reflects the fixed wrapper. Script size includes whitespace, comments and
blocked responses, and excludes prompts and model reasoning.

## Results

| Arm | Bash cases | PowerShell cases | Full scripts | Lines | Bytes |
| --- | ---: | ---: | ---: | ---: | ---: |
| Guide without afdata | 100/108 | 98/108 | 15/18 | 2753 | 87077 |
| Previous guidance per round | 108/108 | 98/108 | 17/18 | 495 | 11898 |
| Revised guidance per round | 108/108 | 108/108 | 18/18 | 412 | 10168 |
| One command as prompted | 108/108 | 96/108 | 17/18 | 36 | 2254 |
| Same commands after policy fix | 108/108 | 108/108 | 18/18 | 36 | 2254 |

Source inspection found a call to the relevant afdata operation in 0,
16, 18 and 18 scripts respectively in the four generated arms. Presence
in source does not prove execution on every path. The previous inventory
script from Luna on Windows used the input directory as the output parent
and reported success on ten incorrect results. The control had 18 refusals
of valid inputs. The revised ordinary scripts used 88.3% fewer bytes than
the control overall. In the staging task all arms passed every case.

| Task | Control passes | Revised passes | Control bytes | Revised bytes | One-command bytes |
| --- | ---: | ---: | ---: | ---: | ---: |
| YAML edit | 64/72 | 72/72 | 45909 | 2013 | 702 |
| Inventory | 62/72 | 72/72 | 19939 | 4010 | 726 |
| Staging | 72/72 | 72/72 | 21229 | 4145 | 826 |

| Model | Control passes | Revised passes | Control bytes | Revised bytes | One-command bytes |
| --- | ---: | ---: | ---: | ---: | ---: |
| GPT-6 Luna | 68/72 | 72/72 | 15130 | 3327 | 794 |
| Claude Haiku 5.5 | 62/72 | 72/72 | 29014 | 4134 | 741 |
| Gemini Helium Medium | 68/72 | 72/72 | 42933 | 2707 | 719 |

The first policy rejected Luna's Windows YAML command before execution.
It used the valid presence guard `--require-existing`, omitted from the
benchmark flag list. One blocked candidate counts as twelve failed cases.
After adding the flag, the exact saved script passed all twelve. The replay
uses the original prompt hash. It is a correction to the evaluator, not
another model sample. The strict wrapper requires one Bash line or three
PowerShell lines, which explains the identical line counts per task.

Across 72 generated scripts, 864 case scores measure just three tasks with
one generation per cell. Results on tasks selected for one-command coverage
cannot estimate coverage of arbitrary shell work. The model samples are
independent requests, but cases for the same script are correlated.

## When to restrict commands

Choose a closed operation only after checking that its arguments express
the entire job. For example, the following Bash answer can be checked with
the [closed profile](README.md#constraining-a-single-operation).

~~~bash
afdata raw file list "$1/data" --recursive --suffix .txt --relative --output-file "$1/inventory.json"
~~~

A blanket restriction would reject useful scripts. We passed the 18
successful revised scripts from the [previous experiments](ROUNDS.md)
through the one-command parser offline. None fit. Those tasks combine
conditions with writes, branching or repeat runs. This is a shape check
of saved responses, not a new generation experiment. Keep the shell for
control flow and restrict only the file operations the tool can cover.
A command-name blacklist cannot prevent an interpreter or a Windows API
from performing the same operation. The benchmark checks syntax and file
results, and provides no host security boundary.
