# Script reliability experiment · 2026-12-27

For these six tasks, the strongest evidence is a replay. A Windows script
asked for byte verification on a single copy. Before the CLI supported
that combination it rejected four valid inputs. After the change the
**same script** passed 10/10 cases, up from 6/10. This demonstrates a
specific correction. It does not estimate how frequently agents will use it.

## Initial comparison

Each cell shows complete scripts passing all ten cases, then cases passed.
All four arms used the same six tasks and shell on each platform.

| Prompt | macOS Bash 3.2 | Windows PowerShell 5.1 |
| --- | --- | --- |
| Plain | 6/6 · 60/60 | 3/6 · 45/60 |
| Guide | 6/6 · 60/60 | 2/6 · 39/60 |
| Guide with optional CLI | 6/6 · 60/60 | 4/6 · 46/60 |
| Guide requiring CLI | 6/6 · 60/60 | 3/6 · 45/60 |

The Bash control already solved the full set using system tools including
Python. Windows failures were refusals on valid inputs. No arm damaged a
fixture on invalid input or returned a false success. The experiment did
not measure a reduction in destructive actions.

## Iteration with the CLI requested

| CLI and reference shown | Bash | PowerShell |
| --- | --- | --- |
| Prior implementation and reference | 4/6 · 47/60 | 2/6 · 37/60 |
| Initial comparison above | 6/6 · 60/60 | 3/6 · 45/60 |
| Single-copy verification and revised PowerShell examples | Unmeasured | 5/6 · 55/60 |
| Final implementation and reference | 6/6 · 60/60 | 6/6 · 60/60 |

The earlier implementation missed the full Bash inventory and report
tasks. On Windows it also missed updating two versions and replacing
literal text. These scores compare separately generated scripts. The
prior implementation was sampled after the initial comparison.

Two shell-specific issues were reproduced on Windows. A null backup
path passed to File.Replace raised an argument exception. Wrapping
ConvertFrom-Json in an array subexpression produced one nested array for
each of zero, one and two paths. The second issue affected the guided
report script in two successive rounds. The final reference explains
both and shows how to pass an intact JSON manifest to collect.

## Interpretation

Claude Haiku 5.5 generated each candidate in a fresh session with tools
disabled and one response per task, platform and arm. The grader ran the
saved code on macOS and a Windows VM with native shells. Windows binaries
were cross-compiled for x86-64. See the [method and fixtures](README.md).
An offline reference script or a rerun of the same candidate contributes
no extra model sample.

The final pass rate describes the **requested** arm. One final Bash
inventory script used Python directly. No compliance filter excluded it.
The CLI, embedded examples and random generations changed together.
The original control arms were not regenerated in every iteration.
Treat the final round as development feedback on known cases. A general
reliability claim needs held-out tasks, more repetitions and multiple
models. In particular, measure wrong writes separately from refusals.
