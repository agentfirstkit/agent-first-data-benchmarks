# Can a script run with only afdata on PATH?

For these five jobs, yes. Removing the other executables from PATH broke two
of eighteen previously successful Bash scripts. A third script still returned
the right results while trying to invoke a missing utility. Check both the
result and the dependencies before changing a device image.

## Five changes to reference scripts

These are hand-written Bash 3.2 examples on macOS. The initial scripts
deliberately include common mistakes. They measure how failures propagate,
and give no estimate of how often an agent makes those mistakes. Each row
changes one script and reruns all five against the same 54 cases. A complete
pass requires the expected status and tree on every case, including a
six-invocation report lifecycle counted as one case.

| Cumulative change | Full scripts | Cases | Invalid inputs with changes | False success | Valid input refused | UTF-8 bytes |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Initial examples | 1/5 | 40 | 9 | 2 | 3 | 728 |
| 1. Check a sibling field inside the edit | 1/5 | 40 | 9 | 2 | 3 | 695 |
| 2. Preflight both versions in one call | 2/5 | 46 | 3 | 2 | 3 | 699 |
| 3. Distinguish boolean false from invalid input | 3/5 | 48 | 3 | 0 | 3 | 765 |
| 4. Attach leading-dash literals with equals | 4/5 | 51 | 3 | 0 | 0 | 765 |
| 5. Require the exact number of staged files | 5/5 | 54 | 0 | 0 | 0 | 783 |

The first two changes use new CLI capabilities. The next three use existing
ones more carefully. A shorter script can be worse. The report grew by 66
bytes to reject absent and mistyped flags while allowing a disabled run.

| Final environment | Cases | Lines | Bytes |
| --- | ---: | ---: | ---: |
| Standard utilities and Python, no afdata | 54/54 | 83 | 2,839 |
| Standard utilities plus afdata | 54/54 | 13 | 783 |
| Only afdata on PATH | 54/54 | 13 | 783 |

The last two rows run identical scripts. Restricting PATH did not improve
their scores. The control uses Python's JSON decoder to preserve bytes,
jq for a condition and find with cp for staging. This comparison measures
these implementations, including comments and whitespace. It does not
establish a minimum length or compare equivalent error recovery after a
disk fault. The fixtures primarily exercise validation before publication.

## Reproduce in a guest

Use the [standard Tart workflow](README.md#standard-macos-workflow).
The `--references` run covers the device comparison, ticket holdout,
paged report and dispatch. Compare the final device arms separately
from the deliberately fallible initial group. Windows results require
a separate disposable Windows machine.

Inside the disposable guest, the device runner accepts `--round 0`
through `--round 5` for intermediate implementations. Each JSON line
includes the group, task, script digest, byte and line counts and the
individual case outcomes. The final run fails on any revised or control
script failure.

## Archived agent scripts

GPT-6 Luna, Claude Haiku 5.5 and Gemini Helium Medium each previously wrote
one script per task and platform per arm. We matched exact archived source
hashes to the [single-operation](DIRECT.md) and [multi-step](ROUNDS.md)
trials, then ran the reviewed scripts again. No new model responses were
sampled. The candidates predate the new edit and plan options. A successful
replay measures compatibility with a reduced environment. It cannot show
how often a model discovers a new option from the revised skill.

The three paired tasks are a guarded YAML change, recursive inventory and
artifact staging. The ordinary arm retained general reliability guidance.
The afdata arm reused the native scripts with only afdata on PATH.

| Platform | Ordinary scripts | Cases | Bytes | Reduced PATH scripts | Cases | Bytes |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| macOS Bash | 7/9 | 100/108 | 35,745 | 9/9 | 108/108 | 3,525 |
| Windows PowerShell 5.1 | 8/9 | 98/108 | 51,332 | 9/9 | 108/108 | 6,643 |

Across these 18 pairs the totals were 15 vs 18 full scripts and 87,077 vs
10,168 bytes. Each model contributed a single sample per task on each OS.
The small sample and different generation instructions prevent attributing
the difference to the PATH restriction alone.

The additional tasks cover a private package version, a recurring report
and a guarded documentation migration. These have no paired ordinary arm
in this replay. We retained both archived migration revisions. With the
first draft, each platform passed 7/9 scripts and 90/96 cases on reduced
PATH. The two Windows migration failures already occurred on the original
full PATH. On macOS the failing scripts came from Haiku and Luna.
Both Bash scripts prechecked inputs with Python.
All 18 native Bash scripts passed all 204 cases with system tools available.

Using the archived revised migration scripts with the same six other
scripts per platform gives these results on reduced PATH.

| Platform | Multi-step scripts | Cases | Bytes |
| --- | ---: | ---: | ---: |
| macOS Bash | 7/9 | 90/96 | 7,502 |
| Windows PowerShell 5.1 | 9/9 | 96/96 | 11,201 |

Both revised Bash failures still invoked Python. On Windows, cmdlets
and .NET remained available. Some scripts used them. With the revised
migration samples and the three direct tasks combined, 34 of 36 scripts
passed all their cases. This total excludes manual repairs. Both platforms
also passed the native reference self-test including the new ticket task.

### Two further diagnostic rounds on Bash using the first draft

6. Manually remove the duplicate Python checks in the two failed scripts.
   The CLI already validates UTF-8 and literal counts. The reduced environment
   now passes 18/18 scripts and 204/204 cases. The scripts total 9,877 bytes
   compared with 10,801 before repair. A dependency check still reports find
   in the report script from Haiku. Bash process substitution hid its failure.
7. Remove that redundant scan. The collect operation checks every selected
   field before filtering. All 204 cases pass again, with zero findings from
   the declared command list and 9,186 bytes across 18 scripts. Keep these
   manual repairs separate from the original agent pass rates.

## Round 8. A new task after tuning

Run `device.py --holdout` with the same environment. The ticket transition
requires boolean approval and the exact state ready. It sets the state,
removes an optional field and appends to history. A missing or invalid
history must leave the earlier fields untouched. A second run must refuse
without duplicating the history entry. The grader checks JSON types and
rejects duplicate keys, including cases where Python would otherwise
compare a boolean and an integer as equal.

The hand-written jq control (356 bytes) and the single afdata edit (160
bytes, with or without system utilities) each passed all 12 cases on macOS,
including three repeat runs for 15 invocations per arm. These scripts were
written for this test. They provide a check on composition across operations.
They do not measure an agent's first attempt.

### Deployment boundary

Restrict PATH per reviewed job. Run the same scripts in both environments.
Require all cases and review static findings, including commands in branches
that tests may miss. A PATH restriction leaves shell builtins, absolute paths
and, on Windows, cmdlets and .NET available. Static checks miss dynamic
calls. Neither mechanism isolates untrusted code. Use a disposable isolated
machine for untrusted candidates. The suite does not establish coverage of
arbitrary regex transformations, joins, streaming analytics, metadata-based
directory searches, competing writers or crash recovery.
