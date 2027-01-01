# Reliability of constrained scripts

**Keep ordinary tools available by default.** For the covered operations a
reviewed script can run with only Bash and afdata. Removing tools from PATH
did not make existing answers more reliable. A stricter contract helped
some models produce short, safe jobs in earlier sampling, but it also
blocked valid work. These measurements do not justify a machine-wide ban.

## Trusted reference scripts

The unit is one submission. It passes only when every case passes, including
the expected status and the file tree after rejection or repeated runs.
Bytes include whitespace and line endings. Each row is scored separately.

| Tasks and environment | Passed scripts | Passed cases | Total bytes |
| --- | ---: | ---: | ---: |
| Five device tasks and promote, macOS ordinary tools | 6/6 | 66/66 | 3,195 |
| Same tasks, Linux Python standard library | 6/6 | 66/66 | 3,324 |
| Same tasks, Bash with afdata on normal PATH, each OS | 6/6 | 66/66 | 943 |
| Same scripts, Bash with afdata on reduced PATH, each OS | 6/6 | 66/66 | 943 |
| Pages, ordinary control, macOS and Linux each | 1/1 | 18/18 | 939 |
| Pages, one call, macOS and Linux each | 1/1 | 18/18 | 171 |
| Pages, pipeline, macOS and Linux each | 1/1 | 18/18 | 243 |
| Dispatch, pipeline, macOS and Linux each | 1/1 | 12/12 | 393 |
| Pages, Windows PowerShell control | 1/1 | 18/18 | 1,077 |
| Pages, Windows PowerShell one call | 1/1 | 18/18 | 217 |
| Pages, Windows PowerShell pipeline | 1/1 | 18/18 | 368 |
| Dispatch, Windows PowerShell pipeline | 1/1 | 12/12 | 558 |

No wrong successes or unexpected writes in the table. The six tasks include
20 valid cases and 46 rejections per arm. Linux uses Python because the
offline Rust image lacks jq. The Windows run covers the two pipeline tasks
and benchmark self-tests only. It cannot establish Windows device parity.

The retained negative control on both Unix systems scored 1/5 scripts,
40/54 cases and 728 bytes. Nine invalid cases changed the tree. Five
invalid cases exited zero, including some that changed the tree. This is
why checking only process status or script length is insufficient.

An early Linux run exposed missing validation of inactive rows. The scalar
selection now validates all rows at the final expansion. An ordered
requirement can instead check just the rows that survive earlier filters.
The final runs include the malformed inactive row and the holdout task.
See [composition](../../docs/composition.md) and [device tasks](DEVICE.md).

## What the tested scripts replace

The first six rows use Bash on macOS and Linux. The last two also ran on
Windows PowerShell 5.1. The shell still passes arguments and propagates
status. The columns describe tested tasks, not general utility compatibility.

| Task | Work moved into afdata | Boundary |
| --- | --- | --- |
| Release note | Check a private flag and change a version without jq or a temporary file | One JSON document, existing string version |
| Update | Replace a shell loop and two independent edits with one plan | Two files, single writer, compensating rollback |
| Refresh | Filter and sort a JSON directory without find, jq or sort | Shell still branches on the enabled flag. Bad input preserves the last report |
| Migrate | Check a mode and replace an exact option without grep or sed | One literal match in UTF-8, stable inputs between calls |
| Artifacts | Select, count, copy and verify without find, xargs, cp or cmp | Exactly two ZIP files, existing destination directory, no overwrite |
| Promote | Check approval and state, set a field, remove a draft and append history | One staged document, repeated transition refused |
| Pages | Expand, validate, filter, deduplicate and sort without a separate parser | Finite protocol input, successful terminal and EOF required |
| Dispatch | Gate a report and project enabled primary members without shell loops | Stable inputs, separate gate, exactly two names |

These checks do not establish support for general regular expressions,
arbitrary query languages, permissions management or unbounded streams.

## Replay of submitted answers

We reused reviewed answers for inventory, replacement, settings and pages.
The ordinary row is archived. All other rows used fresh offline Tart clones
running macOS 26.6.2. Each of the 63 replay records matched the archived
model, task, arm, prompt SHA-256 and script SHA-256. There are 47 distinct
submissions by trial identity. The second PATH reuses 16 of them.
No new model calls, local inference or repair attempts were made.

| Generation and execution | All cases per script | Cases | Valid completed | Valid refused unchanged | Valid blocked | Changed on failure | Lines | Bytes |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Ordinary tools, historical | 3/16 | 128/200 | 26/96 | 60 | 10 | 0 | 2,004 | 53,737 |
| Minimal prompt, ordinary PATH | 4/16 | 138/200 | 34/96 | 52 | 0 | 10 | 963 | 29,698 |
| Identical submissions, minimal PATH | 4/16 | 137/200 | 33/96 | 53 | 0 | 10 | 963 | 29,698 |
| Strict A | 10/15 | 164/190 | 75/90 | 6 | 9 | 0 | 19 | 1,872 |
| Strict B | 9/16 | 120/200 | 61/96 | 4 | 31 | 0 | 16 | 1,699 |

Zero invalid inputs were accepted and zero wrong results exited successfully
in these rows. A blocked case always fails even when the input is invalid.
Strict A blocked two scripts and B blocked six. A lost one incomplete provider
response before grading. See [prompt cards and earlier scores](GUARDED.md).

| Hosted model and reported precision | Strict A | Strict B |
| --- | ---: | ---: |
| DeepSeek V4.1 Flash, ModelRun FP4 | 4/4 | 4/4 |
| Gemma 3 12B, NextBit INT4 | 1/4 | 2/4 |
| Qwen 3.5 9B, Darkbloom FP4 | 3/4 | 1/4 |
| Qwen 3.5 9B, SiliconFlow FP8 | 2/3 | 2/4 |

Only the paired PATH rows isolate command availability. One Qwen settings
case (already enabled) passed only with ordinary PATH. Ten failures still
changed the tree in both environments. Preflight cannot make a sequence
of independent writes transactional.

Compared with the original reader, two minimal answers using payload-relative
paths lost four cases each. Minimal full passes fell from 6 to 4. Across
both strict rounds the full-event reader raised page passes from 0/8 to
4/8. Migrate event pointers explicitly. Do not infer path roots from data.

The replay predates the final diagnostic destination alias check. None of
the replay arms measures that check. Direct argument arrays have their
[own experiment](POLICY.md). The archived prompts exposed the task families.
These data cannot estimate first-answer reliability under the new Skill,
repair success, or the causal effect of strict generation. A promotion test
needs independent repetitions, a fresh holdout, fixed endpoints and separate
prompt and executable comparisons. Actual utility calls and redundant steps
were not instrumented. A reduced PATH only tests dependency sensitivity.
