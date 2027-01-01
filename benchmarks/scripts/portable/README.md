# Can an agent deliver a portable Bash script?

A script earns one pass if it arrives within budget and gets **every case
right on Linux and macOS**. We tested what happens when Pi gets a new tool
and a short introduction to it. We separately measured whether the delivered
script actually used that tool for the required change.

[中文报告](report-zh.md) · [Study design](METHOD.md) · [All pairs](pairs.csv) · [Reproduce](REPRODUCE.md) · [Two public tasks](public/README.md)

The [Terminal-Bench follow-up](terminal/README.md) checks whether the recorded
actions still work after removing afdata or reformatting JSON Lines.

**Agents passed 11/18 times using Unix tools and 13/18 with afdata
available. Only 1/18 in the second group passed using afdata for every
required change.** Both extra passes came from
scripts that never invoked it. We have no evidence from those wins that
an afdata operation caused the improvement.

| Group | Pairs | U passed | A passed | Both | Only U | Only A | Neither | A used correctly |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| **Data tasks** | **18** | **11** | **13** | **11** | **0** | **2** | **5** | **1** |
| Conditional JSON edit | 6 | 2 | 3 | 2 | 0 | 1 | 3 | 1 |
| Two literal replacements | 6 | 4 | 4 | 4 | 0 | 0 | 2 | 0 |
| Sorted file list | 6 | 5 | 6 | 5 | 0 | 1 | 0 | 0 |
| GPT-6 Luna | 6 | 6 | 6 | 6 | 0 | 0 | 0 | 1 |
| DeepSeek V4.1 Flash 1214 | 6 | 4 | 5 | 4 | 0 | 1 | 1 | 0 |
| Gemma 4 31B IT | 6 | 1 | 2 | 1 | 0 | 1 | 4 | 0 |
| **Byte control** | **3** | **3** | **3** | **3** | **0** | **0** | **0** | — |

The task and model rows each partition the same 18 pairs. In the first
DeepSeek JSON pair, U hit the reply limit and A produced a working
386-line script. In the second Gemma file-list pair, U failed six valid
inputs. A used NUL-delimited sorting and escaped each name in Bash.
All six byte-control scripts used `head`. The [separate follow-up](#what-changed-when-we-asked-directly)
tests what happens when the system explicitly requests afdata.

## What the agent could do

- Each model started a fresh Pi 1.12.0 session for each slot. It could read,
  write, edit, run Bash, design its own tests, inspect errors from both
  guests and revise until it stopped or exhausted a budget. It never saw
  the references or the hidden checks. Only `solution.sh` was submitted.
- **U** offered Bash, [33 common programs](../profiles.py) and [Unix guidance](../pi/unix-tools.md).
  **A** also listed afdata on PATH and included [an introduction](../pi/afdata-tools.md)
  in the system prompt. No skill was loaded. The user prompt was identical.
  Neither group could use Python, jq or an external parser for the script.
  A measures the combination of availability and guidance.
- We used OpenRouter with [three fixed model IDs](plan.csv). Each model
  saw three data tasks twice per condition in reversed order on the second
  repetition. One further pair per model covered plain bytes. There were
  **42 independent starts**, with 18 data pairs and 3 byte pairs.
- All sessions used fresh offline arm64 guests. Linux used Apple container,
  `rust:1.100.1-trixie`, kernel 6.18.5 and Bash 5.2.37. The Tart guest used
  macOS 26.6.2 and Bash 3.2.57. Python served as test infrastructure.
  See [the method](METHOD.md) for time, token, tool and continuation limits.

## Could both sides solve the tasks?

Yes. Before sampling, both [human reference sets](../portable_refs.py)
passed [48/48 cases](controls.csv) and 77 invocations on **each OS**.
The reference code illustrates how much implementation work one command
can cover. Line counts below include comments and blank lines and depend
on the chosen implementations.

| Required effect | Cases | U reference lines | A reference lines |
| --- | ---: | ---: | ---: |
| Check a boolean and update an integer without reformatting JSON | 18 | 15 | 4 |
| Replace exactly two literal matches, keeping surrounding bytes | 13 | 13 | 1 |
| Publish sorted JSON for filenames with quotes, tabs and line breaks | 10 | 17 | 1 |
| Copy the first 17 bytes without overwriting a destination | 7 | 3 | 3 |

The human solutions demonstrate feasibility. The generated scripts tell
a different story about the amount of code an agent actually writes.

## Delivery, errors and effort

| Data tasks only | U | A |
| --- | ---: | ---: |
| On-time submissions | 14/18 | 17/18 |
| Scripts that reached execution | 13 | 17 |
| Median lines in the 11 pairs that both passed | 93 | 99 |
| Tool starts across all 18 sessions | 207 | 228 |
| Agent seconds across all 18 sessions | 1,306.908 | 1,453.531 |
| Cumulative Pi tokens including cache reads | 3,714,377 | 2,673,682 |

Three DeepSeek JSON slots ended at the reply limit after one continuation
(two U and one A). Gemma returned no file in one U replacement slot and
exceeded the turn budget in the other. Its last snapshot is archived for
diagnosis. A separate U script had a Bash syntax error. All count in the
denominator. One macOS boot failed before model contact and was restarted.
The counters stop an agent when the limit is observed, so an abort can
appear after the nominal turn limit. Times include tool use and provider
latency. Cumulative tokens are not a bill.

| Executed submissions | Steps reached | False successes | Failed steps with changes |
| --- | ---: | ---: | ---: |
| U on Linux | 259 | 3 | 3 |
| U on macOS | 259 | 3 | 0 |
| A on Linux | 347 | 13 | 13 |
| A on macOS | 344 | 16 | 16 |

A false success is a failed step that exited zero. A wrong change means
a step failed and changed files. These categories can overlap. Some cases
stop before a second invocation. The totals exclude missing, over-budget
and blocked submissions. The groups have different exposure, so compare
the denominators and the [individual failures](evidence.csv). All the
false successes came from Gemma scripts that did their own data processing.

For each A script we checked that recording calls left its clean behavior
unchanged. Correct use requires a joint pass and a successful task-specific
operation on **every necessary change** on both platforms. Looking up help
or reading a value alone cannot qualify. Only one script met that bar.
A separate run refused its target writes before execution. It rejected all
5/5 attempts on each OS without changing the files.

## Why the original scores changed

After the first grading pass we found an unintended gate. Static analysis
blocked ten scripts on a possible empty-array expansion. The failure
depends on the Bash version, shell options and surrounding code. The task
required working Bash, with no requirement to clear these diagnostics.
One other script had invalid syntax.

We retained the [first verdicts](with-lint.csv), with U at **7/18** and
A at **8/18**, and reran the same submissions against the same cases on
both systems. For these study profiles, prohibited commands still block
execution. The guest checks syntax with Bash. Other diagnostics are
recorded and the tests judge the behavior. The invalid script still
fails. No model was asked for a replacement. The offline check rebuilds
the earlier verdicts from the saved diagnostics. This correction was
made **after observing results**. Historical studies keep their own rules.

## What changed when we asked directly

After reading the first six pairs, we [planned a follow-up](requested/METHOD.md)
before grading. We kept every original result and added this instruction
to A for 12 fresh sessions.

> Use afdata in the delivered script for the data operations it supports. Keep Bash for control flow and Unix tools for other operations.

No program was blocked to induce use. **7/9** data scripts passed on both
platforms. **6/9** passed and used the target operation for every change.
The three byte controls also passed. Each model got one attempt per task
in this extension. Its timing and sample size differ from the primary
study, with no simultaneous control. Treat the change in adoption from
1/18 to 6/9 as a reason to replicate.

| Model | JSON | Literal text | File list | Byte control |
| --- | --- | --- | --- | --- |
| GPT-6 Luna | Pass via afdata | Pass via afdata | Pass via afdata | Pass via head |
| DeepSeek V4.1 Flash 1214 | Pass via afdata | Pass via Bash | Pass via afdata | Pass via head and afdata |
| Gemma 4 31B IT | Pass via afdata | Failed | Failed | Pass via head |

The six scripts using the requested data operation rejected all **39/39**
injected failures per OS and left the files unchanged. In the byte control
DeepSeek used `afdata raw run --output-file` to publish the output of
`head -c 17`. There was no afdata target for this control.
Gemma's two data failures used shell code for escaping. Its file-list
script called `/bin/bash` explicitly through `xargs`, contrary to the
instruction about executable paths. It failed the filename escaping
case. Its replacement script refused a valid input and corrupted a
literal backslash replacement. The two false successes on each OS both
changed files, across 192 executed steps per OS.

Inspect the [plan](requested/plan.csv), [session counters](requested/sessions.csv),
[scripts](requested/submissions.json), [per-OS evidence](requested/evidence.csv)
and [joint verdicts](requested/joint.csv).

## What to take away

**Specify the operation you want the script to delegate.** On the JSON task,
Luna's first optional script was 204 lines. It parsed JSON in awk and used
`afdata set` for the edit. With the direct request, it used typed reads
and the edit in 66 lines. Both passed. The four-line reference shows which
extra checks were already covered by the commands. That example explains
a useful design goal. The matched medians give no general evidence of
shorter agent-written scripts.

The next comparison should pair the direct request with the optional
condition in the same time window on new tasks. Include tasks where an
ordinary command is sufficient. Keep incorrect writes and false successes
visible even if the total number of passing scripts rises.

The two [external checks](public/README.md) also found no full-pass
difference. Both groups got one out of three perfect channel reports and
two out of three correct log summaries. Those agents delivered files
directly in Linux. These scores stay separate from the portable scripts.

## Limits and audit trail

- We picked three tasks that afdata supports and a byte control.
  Repetitions, operating systems and individual cases do not turn these
  into dozens of independent tasks. Results are descriptive. There is no
  estimate here for arbitrary shell work or for a user with Python or jq.
  The [earlier 25-task comparison](../unix-model-report-zh.md) used a
  different feedback process and cannot be pooled with this one.
- We kept the common Bash prompt intact, including a redundant PowerShell
  sentence and a test example that mentions only ROOT. The replacement
  task specifies the two additional arguments. We did not assess concurrent
  writers, large files, failures during a real disk write or full arbitrary
  JSON parser coverage. Passing cases cannot prove general correctness.
- PATH controls visibility. Guest isolation protects the host. The two
  have different roles. Some agents tried unavailable programs or used
  absolute paths while making examples, including `/bin/cat`. We saw no
  successful use of an external Python parser. The audit observes a target
  call and its effect on the tree. It cannot attribute every byte to a
  particular process or detect every possible bypass.
- We reviewed generated scripts and tool traces before running each batch
  in fresh guests. Each case got a new workspace. The live guest binaries
  and the grading binaries matched by hash. The CLI's package introduction
  was refreshed after sampling. We rebuilt both binaries and replayed the
  archived sources, including the budget snapshot. All 76 primary and 24
  follow-up script and platform records matched apart from the new binary
  hashes. The published agent programs are untrusted
  text. Follow the [guest replay instructions](REPRODUCE.md).
- The [plan](plan.csv), [sessions](sessions.csv), [scripts](submissions.json),
  [platform evidence](evidence.csv), [joint scores](joint.csv) and
  [pairs](pairs.csv) let readers recompute results without a provider key.
  Source hashes and counts check internal consistency. Private tool logs
  and provider responses are excluded.
