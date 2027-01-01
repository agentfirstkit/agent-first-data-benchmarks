# Do scripts actually complete the work?

2026-12-28. Use whole scripts, required writes and false successes together.
An implementation that exits 1 on every input gets 16/30 in the original
suite and 22/54 after expansion. It completes zero tasks and zero required
writes. Even a high rejection count cannot establish that input was checked.

## What changed

- Retain the original ten scenarios per task and append eight inputs withheld from the models
  per task. Six require changed output. Two require a safe rejection.
  The extra cases cover creation, hidden files, escaping, whitespace,
  case-sensitive deduplication, nested keys before the intended key,
  different voting majorities, late vetoes, type errors and partial updates.
  These are new inputs for familiar tasks, not independent new workloads.
- A disabled refresh must preserve exact bytes. Semantic JSON equality
  previously let a reformatted report pass that check. Direct signal exits
  and statuses 126 and 127 get no credit for rejecting invalid data.
  These are status conventions. A script can still mask an internal failure.
- A retry's last outcome used to determine whether its case counted as
  valid or invalid. Now first-call measures have fixed denominators. Each
  model sees 32 valid first calls, including 27 required changes, and
  22 invalid ones. Score a lifecycle as one scenario and fail it at the
  first wrong step. Only a script passing all 18 scenarios is complete.
- The revised [Skill](../../skills/agent-first-data/SKILL.md) shows the
  Bash kit loader, typed conditions, a portable empty-array loop, and how
  to validate and publish directly instead of managing temporary files.

## Matched comparison

Use the [same six routes as the original experiment](COMPOSITION.md).
Request one fresh answer per task and arm with a 12,000-token ceiling.
Keep reasoning off except low on Helium. Preserve the original public
prompts for this comparison except for the updated Skill. No repair or
feedback. Strip one enclosing code fence. A truncated or multi-block
answer earns zero and is never executed. Three standard answers and one
Skill answer were excluded this way. Bash syntax failures also earn zero.
The standard arm offers Bash, system utilities and Python 3. The Skill
arm restricts PATH to afdata. The two factors change together.

[Individual scores](composition-audit.csv) include the prior four-model
batch replayed without regeneration, marked `prior-`, and the new six-model
batch. Script and prompt digests were checked against the graded inputs.
The older `prior-steps` diagnostic used a separate reference. Do not
compare its model count directly with the six-model run. Empty binary
digests are expected on control and unsubmitted rows. Source bytes exclude
the installed kit. The same submitted scripts ran in an offline Tart clone
and an offline Linux container. Treat them as paired, not independent.

| Fresh answers | Standard | Revised Skill |
| --- | ---: | ---: |
| Complete scripts, original ten cases only | 5/18 | 5/18 |
| Complete scripts, expanded suite | 5/18 | 5/18 |
| Required first writes | 45/162 | 45/162 |
| Valid first calls | 59/192 | 56/192 |
| Scenarios including rejections | 153/324 | 159/324 |
| Wrong result with exit zero | 1 | 15 |
| Changes on nonzero exit | 0 | 0 |
| Bytes across 14 matched submissions | 59,604 | 32,334 |
| Bytes across five matched complete successes | 22,470 | 4,724 |

These figures agree on both systems. Helium passed all three tasks
and Luna passed quorum and rollout in both arms. No other model completed
a task. Across the same six routes the [earlier sample](COMPOSITION.md)
had 5/18 standard and 2/18 Skill successes. Each cell is one generation.
The change in samples, CLI and guidance prevents causal attribution.
The extra inputs found no new whole-script failure among the original
successes in either replay or fresh batch.

All 15 Skill false successes came from one Gemma rollout answer. It piped
values into an unavailable `tr`, ignored the failed assignments and
exited zero. The configured direct-command checks missed that script.
A clean preflight is not a safety guarantee. On the prior four-model
sample the old Skill had 24 nonzero exits with changes on this expanded
suite. Comparing raw counts across suites of different sizes is misleading.

Only the synthetic ROOT tree and process exit are scored. Content checks
cannot detect a redundant read, a write followed by restoration, or
a change outside ROOT. No terminal event was graded.

## Is the routing question ambiguous?

Both of Luna's first answers looked for a health file inside each data
directory. DeepSeek's Skill response considered several incompatible layouts
and returned multiple code blocks. Run the original wording by taking the
routing docstring from revision `1f502b997`. The current public question
adds the exact sibling paths, the top-level field rule, hidden entries,
creation of a missing output and required-input behavior. No implementation
directions or fixtures were added. The first comparison above keeps the
original wording.

A [separate fresh routing sample](routing-layout.csv) used the clarified
question and the same grader. It changed no expected tree. In both arms,
complete answers rose from 1/6 to 3/6 on both systems. Helium stayed green,
Luna and DeepSeek passed after clarification. Qwen FP8 tried to delete
`/dev/null` in its standard answer. Gemma's standard answer used a fixed
path under `/tmp` outside the workspace. Both were withheld before execution
and count as unsuccessful attempts. The Skill arm had 11 wrong successes
in Gemma's answer. Sampling variation and the changed prompt both matter.
This follow-up cannot replace a failed answer in the first comparison.

Use `bash benchmarks/scripts/linux.sh --prompts` or the Tart prompt export.
Send the public prompt only, inspect the returned script, then run the
[reviewed manifest workflow](README.md). Review path targets before
execution even for temporary files. Keep every scheduled attempt in the
denominator, including withheld or incomplete submissions.

## Reference checks

Both trusted macOS implementations (Python in Bash and afdata in Bash)
passed 54/54, as did the trusted Windows PowerShell implementation. The
Windows VM did not run generated programs. Its scores establish task
feasibility only. The plain and Skill model scores above are Bash results.

## Replaying the missing tr dependency

The [denial experiment](README.md#deny-a-command-and-stop-the-bash-job)
replayed the identical Gemma rollout answer (script digest beginning
`e0be580d4413`) on both systems. A missing `tr` yielded 15 false
successes per system. With the substitute, all 18 cases per system
reported `shell_command_not_allowed` for `tr`, terminated by SIGKILL,
with no tree changes and no false successes. This is zero task passes.
The interception prevents a misleading success without repairing the job.
