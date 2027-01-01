# Does afdata help an agent write reliable scripts?

> **Looking for the 41-task results & model scripts?** Browse all 41 numbered
> tasks (`01-packages` through `41-adoption`) — each with its verbatim prompt,
> per-OS/model scoreboard, and all 678 delivered scripts — under
> [`results/2027-01-41-task-native/scripts/`](../../results/2027-01-41-task-native/scripts/).
> This directory holds the reproduction harness (`tasks.py`, `checks.py`,
> `pi/terminal_tasks.py`) and earlier historical studies.

## Native experiments with required afdata use

Use [the single runner](runner-zh.md) for native Pi CLI sessions, resumable
parallel task pairs, Linux grading, execution audits and a Chinese report.
The same runner can replay saved Bash on macOS and run a separate paired
Windows PowerShell 5.1 pilot using a stopped UTM test template.
To generate and test scripts independently in Linux Bash, macOS Zsh and
Windows PowerShell, use `native DIR --source PILOT --windows-base NAME --tasks FIRST LAST --smoke`.
The inclusive range follows the pilot's registered task order. This checks
the reference scripts and Pi offline. Use `resume DIR --jobs 8` for paid
sessions, grading and the report, with one concurrency limit across systems.
Run a three-task pilot with `bash benchmarks/scripts/run.sh start DIR --config CONFIG --pilot --jobs 8`.
The required-use treatment and Linux-only results are separate from the
optional Skill comparison below.

## New agent benchmarks

Follow the [submission standard and report template](standard-zh.md) and
[the two-condition study plan](portable/standard/README.md).
Give both groups room to finish. Compare strict passes first, then the
resources each group needed to solve the same tasks.

- Pair Unix with optional afdata and Skill access on all 41 tasks. Start
  fresh sessions and rotate the order. Pin one low-cost endpoint per model
  across conditions, disable fallbacks and check receipts. Report reminders
  separately. Keep every assignment in its original group.
- Use monetary mode with `"slot_budget_usd": "0.20"` as a safeguard,
  65,536 output tokens per reply and 30 minutes per session. Leave cumulative
  tokens, turns, tool calls and public repairs uncapped. Set an independent
  budget for the whole run. The controller settles after each reply and
  tracks each model separately. A final reply can cross a threshold.
  A strict spending cap needs separate enforcement across all billing channels.
- Report deliveries and strict passes separately, including gains, losses,
  stops and missing grades. On tasks both groups passed, compare cost, token
  and tool usage, time, script size and repairs. Also report all spending
  including failures, cost per strict pass and observed tool adoption.
- Count strict passes costing at most $0.01, $0.02, $0.05 and $0.10 from
  the same sessions. Keep the denominator fixed. Submit the frozen plan,
  anonymized task results, paired comparisons and verified snapshot.

## Earlier study designs

Keep the following settings with their original studies for reproduction.

The [paired build study](portable/compact/README.md) compares two builds
of the CLI and Skill on the same tasks with DeepSeek and Luna. Both runs
include an independent Unix control. Preparation and verification are offline.

The [registered 41-task study](portable/agent-cost/README.md) compares
six models across three conditions and three more models across two.
See the [protocol in Chinese](portable/agent-cost/protocol-zh.md) for the
pass criteria, sampling order, budgets and data retention.

The [two-cent pilot](portable/budget/README.md) tested five models on
ten tasks. Its two tables show pass rates and costs, then relative
changes from Unix using the same [150 sessions](portable/budget/sessions.csv).

The [Luna comparison](portable/luna/README.md) tests 41 tasks with Unix
tools, the afdata Skill, and the same Skill plus a reminder on each request.
It includes hidden layout changes, complete scripts and token accounting.
See the [Chinese report](portable/luna/report-zh.md) and [per-task scores](portable/luna/scores.csv).

See the earlier [portable Bash study](portable/README.md) for three models
using Pi to write, run and revise scripts on Linux and macOS. It separates
joint correctness from actual use of afdata. The study includes the
[submitted scripts](portable/submissions.json), [replay instructions](portable/REPRODUCE.md)
and [two third-party tasks](portable/public/README.md). See also the
[report in Chinese](portable/report-zh.md).

See the earlier [paired Bash experiment](PAIRED.md) for 25 tasks, three environments
without Python for candidates, and joint Linux and macOS checks. Read the
[model results](unix-model-report-zh.md) and [per-script evidence](unix-model-evidence.csv).
Separate [reference results](unix-report-zh.md) and [per-task controls](unix-controls.csv)
check what a known working implementation can achieve.
The [Pi pilot](pi/README.md) lets agents test their own examples on both
systems. See the [guarded edit results](set-adoption-report-zh.md) for a
comparison of correct writes and actual command use, and the [command
policy experiment](pi-policy-report-zh.md) for the effects of disabling
utilities during debugging. The [cold-start experiment](pi-discovery-report-zh.md)
checks whether the agent discovers and correctly uses the CLI without a named
tool in the user request. The [follow-up](pi-guarded-report-zh.md) compares
two skill bodies on fixed updates and decisions that require reading data.
The [multi-model study](pi-prompt-report-zh.md) compares ordinary skill
discovery, a Bash program list and short system instructions. It includes
a separate test of an executable example.
See the earlier
[five-environment report](paired-report-zh.md) and [per-slot evidence](paired-evidence.csv)
for the experiment that allowed Python.

See [multi-step Bash comparisons](COMPOSITION.md) for fresh generation with branching, retries and partial state.

See the [fresh paired trial](blind-report-zh.md) with same-model repairs and [per-slot evidence](blind-evidence.csv).

See [frozen delivery](DELIVERY.md) for static repairs, execution failures and severity. Read the [test report in Chinese](delivery-report-zh.md).

See [earlier reliability results](RELIABILITY.md) for the matched PATH replay and cross-platform checks.

See [which utility operations can be omitted](TOOLS.md) for coverage and quantized model trials.
See [the protocol pipeline comparison](PIPELINES.md) for partial streams and staged decisions.
Start with [the reduced PATH experiment](DEVICE.md) for the device decision.
See [direct comparison with ordinary shell tools](DIRECT.md) for three single-operation tasks.
Start with [one-time and recurring scripts](EVERYDAY.md) for ordinary multi-step shell tasks.
See [three rounds of paired trials](ROUNDS.md) for changes to the script guidance.
See [the first comparison](RESULTS.md) and [the new task comparison](NEW-TASKS.md) for results and limitations.

The unit of comparison is **one complete script**. An attempt passes only if it
gets every case right, including the exit status and what stays on disk. A
script that rejects all input will fail every valid case. Track damage and
false success separately, even when the overall pass rate improves.

For multi-decision workloads use the [composition audit](COMPOSITION-AUDIT.md).
The current three tasks have [90 scenarios](ASSESSMENT.md). Reports count valid and invalid
**first invocations** separately. `required_changes` is the subset of valid
first invocations that require different output bytes or new paths.
`required_changes_passed` gives successful first writes. A later failed
retry still fails the whole scenario and script. Always report both.
Invalid inputs require a nonzero exit and no changes. Direct signal exits
and statuses 126 and 127 cannot earn rejection credit. A wrapper that
converts every error into status 1 can still get rejection credit.

## Standard macOS workflow

Run all benchmark code in a fresh Tart VM. The host only prepares the
image, transports files and receives results. Never source a candidate or
run the grader on the host. Use a reviewed arm64 afdata artifact from the
revision being compared. The controller does not build or execute it.

From the repository root, prepare the reusable local base and verify it
with the reference suite. The first image download is about 27 GB.

```sh
bash benchmarks/scripts/tart-image.sh
python3 -I benchmarks/scripts/tart_vm.py --afdata /path/to/afdata --references > references.jsonl
```

The default base is `afdata-macos`. Use `--base NAME` for a prepared local
macOS image with the Tart Guest Agent, Python 3, Bash and jq. Record the
image digest when preparing a campaign. Keep the base stopped. Each run
clones it under a unique name, boots without host directory shares or
clipboard, and uses a disconnected network socket. The guest agent receives
an archive over the VM control channel. The guest also denies network
access and limits writes to the temporary workspace. No credentials are
needed inside the guest. The controller stops and deletes its own clone
on completion, failure or an ordinary interrupt. No host fallback exists.

A batch shares a guest. Review every script first and split batches for
separate trust domains. A forced host shutdown can leave a clone behind.
Inspect `tart list` and remove only the exact orphan named in the run log.
Tart does not support Windows guests. Use a separate disposable Windows VM
for native Windows PowerShell 5.1 measurements.

The reviewed programs cover a guarded setting, recursive
inventory, typed collection, literal replacement, guarded YAML updates,
TOML package discovery, artifact staging, maintenance edits and periodic reports. Inventory and report collection
each use one CLI call on both shells. The first comparison predates this
simplification. Additional checks
exercise a plan, its recovery record, verified copies and child timeouts.
The checks do not
contact a model or establish an agent success rate. The separate
`scripts/test.sh bench` measures library throughput.

## Scope

Use Python 3.9 or newer for the harness. Launch each candidate with `/bin/bash`
in an isolated Unix guest or Windows PowerShell 5.1 on Windows. The selected
arm controls the programs on the candidate PATH. Record OS, shell and model
build with the campaign. Start each independent answer in a clean session.
Keep the public history within one answer when testing iterative repairs.

| Task | Operation | Failure modes |
| --- | --- | --- |
| `update` | Update two existing versions | Nested or escaped keys, damaged second file, partial write |
| `reports` | Collect successful report IDs | Hidden inputs, empty and singleton arrays, invalid types |
| `copy` | Copy a list of files | Duplicate names, overwrite, traversal, spaces and CRLF |
| `settings` | Enable an existing boolean | Missing or wrong types, accidental creation, idempotence |
| `inventory` | Recursively list matching files | Hidden directories, literal suffixes, ordering, collisions |
| `replace` | Replace one literal occurrence | Regex characters, invalid UTF-8, ambiguous matches |
| `matrix` | Update a nested CI parameter | Stale values, same key in another job, invalid YAML |
| `packages` | Inventory project names from TOML | Exact basenames, hidden packages, escaped strings, invalid metadata |
| `artifacts` | Stage two build outputs | Wrong count, conflicting basenames, binary data, partial writes |
| `release_note` | Change a private package version | Wrong flag, escaped keys, unrelated nested fields |
| `pages` | Filter paged protocol events into a recurring report | Late errors, incomplete input, recovery and preservation of prior output |
| `dispatch` | Check a gate and combine filters across nested arrays | Invalid gate, type errors at different stages and final cardinality |
| `promote` | Move a ticket from ready to active | Typed approval, late append failure, repeat invocation |
| `migrate` | Change a guarded documentation example | Bad mode, invalid UTF-8, duplicate matches, repeat runs |
| `refresh` | Rebuild a periodic failure report | Disabled runs, stale output, recovery, malformed inputs |

The [task registry](tasks.py) also includes [three multi-step tasks](composition.py),
[three blind tasks](blind.py) and [four paired tasks](paired.py). One refresh case contains six successive runs in one directory. The grader also checks directory entries. Historical
results collected with other prompts and scoring rules belong to separate
campaigns. This suite does not simulate network failures, competing writers,
power loss or rollback after a disk error.

## Compare like with like

| Arm | What the model sees | CLI available to the script |
| --- | --- | --- |
| `unix` | Bash and the common Unix utility list, no Python | No |
| `unix_optional` | Same plus the CLI and reference, use optional | Yes |
| `afdata_only` | Bash builtins and afdata only | Yes |
| `plain` | Task and environment | No |
| `guide` | Same plus general scripting guidance | No |
| `optional` | Guide plus the CLI quick reference, use optional | Yes |
| `required` | Guide plus the same reference, use requested | Yes |
| `native` | Stronger direction to use afdata and normal shell control flow | Yes |
| `minimal` | Shell control flow with only afdata on PATH | Yes |
| `checked` | Same response as native, one repair on a static finding | Yes |
| `declared` | Explicit command restrictions before generation, preflight before scoring | Yes |

Compare `guide` with `required` to measure the effect of adding the CLI,
its reference and the instruction to use it. Compare `optional` to inspect
adoption. A request to use the CLI does not guarantee a call. Retain scripts
and check what they actually do. Keep model, tool access, generation budget,
sampling and number of repetitions fixed. Randomize generation order. Keep
failed attempts, including those that fail to parse. Record missing model
responses separately and do not silently count an incomplete matrix.

For `minimal`, the harness launches the shell by absolute path and gives the
candidate a private PATH containing only afdata. This leaves builtins and
absolute paths accessible. Windows also retains cmdlets and .NET. Inspect
`preflight_issues` and the report count `scripts_with_preflight_issues`
separately from functional passes. A null count means an audit was missing.
A missing command in process substitution can leave the final status zero.

## Deny a command and stop the Bash job

For a denial experiment set `"deny_tools": true` on a reviewed `minimal`
Bash entry, or use `grade --arm minimal --deny-tools` inside the isolated
guest. Leave it off on a paired entry to measure missing tools. The inputs,
script bytes, and prompt stay identical. Reports use `minimal-deny-tools`
for the enforced replay.

```json
[
  {"script":"job.sh","task":"rollout","arm":"minimal","model":"example","repetition":1},
  {"script":"job.sh","task":"rollout","arm":"minimal","model":"example","repetition":1,"deny_tools":true}
]
```

The harness copies [one tiny substitute](deny-tool.sh) under every name
in [the Bash command policy](preflight.py) in a private PATH. No system
binary is modified. The runner starts each invocation in its own session,
reserves descriptor 9 for diagnostics and exports the process group ID.
The substitute uses `afdata emit error` without forwarding arguments or
reading stdin. It then sends SIGKILL to that group, including the parent
Bash and pipeline siblings. The first event appears under `denial` in the
case record. A `tool_denied` outcome always fails, even on invalid input.

Use this only inside the disposable runner. Forced termination skips EXIT
traps. Prior writes and concurrent writes are possible. The grader still
checks the tree. This tests ordinary command lookup. Absolute paths,
functions, new sessions and tampering with the environment or descriptor
can bypass it. Keep guest isolation and candidate review.

## One trial

1. Generate the prompts in the guest. Send only the selected task and arm's
   `prompt` value to the model. Keep fixtures and the repository private.

   ```sh
   python3 -I benchmarks/scripts/tart_vm.py --prompts > prompts.jsonl
   ```

2. Save the answer, review it and place the script beside `reviewed.json`.
   The manifest is an array. Include a sibling `revision` only for an
   allowed repair. Use `.json` for argument arrays and `.sh` for Bash.

   ```json
   [
     {"script":"candidate.sh","task":"settings","arm":"minimal","model":"example","repetition":1}
   ]
   ```

3. Grade in a fresh clone with the same artifact. By default the controller
   reads `target/gate/afdata`. Override with `--afdata PATH` on each call.

   ```sh
   python3 -I benchmarks/scripts/tart_vm.py --reviewed reviewed.json > trials.jsonl
   ```

4. Accept results only when the controller exits zero and every expected
   trial has a record. Compare full passes, invalid-input changes, false
   successes and total bytes for the same set of tasks. The underlying
   `run.py` commands described below are guest operations.

The report includes `lines_total`, the total number of source lines across
the scripts in each arm, including comments and blank lines. Compare it
only for matched samples. A short script can still fail every valid case.

The report rejects duplicate attempts, incomplete case lists and unmatched
task/repetition sets across submitted arms of a model and platform. Use
separate result files for different campaigns. A change of binary within
one model and platform, or a different prompt between repetitions of a
task and arm, fails comparison. The paired section also reports `lines_delta` and `script_bytes_delta`
for the whole matched set. A negative number means less source than the
control. Missing byte measurements yield null. It shows which tasks and
repetitions gained or lost a full pass against the guide (otherwise plain).
Pairing matches tasks and repetitions, without assuming identical model
sampling or independent cases. Script, prompt and binary
digests identify artifacts. The prompt digest describes the local template
at grading time. Keep the original prompt as well.

## Reading the result

A new working directory is populated for each case. The grader compares the
tree inside ROOT, including empty directories, names and file bytes. Only
declared JSON outputs allow structural comparison and an optional UTF-8 BOM.
Permissions, timestamps, writes outside ROOT and transient intermediate
states are outside the score. Each case has a 30 second deadline.

| Verdict | Meaning |
| --- | --- |
| `pass` | Expected status and final tree |
| `damage` | Invalid input changed the tree |
| `false_success` | Zero exit despite invalid input or an incorrect final tree |
| `refused` | Valid input rejected with no changes |
| `changed_on_failure` | Valid input failed after changing the tree |
| `timeout` | Exceeded the deadline, with the change flag recorded separately |

The grader exits successfully when it has measured a candidate, even when
that candidate failed. Infrastructure failures produce no successful trial
record. Each failure category counts a script at most once. A script may
belong to several categories. Ten cases on the same script are correlated.

To add a task, register a case generator in `tasks.py`. Its docstring is the
public task. Give each case a stable name, input tree, positional arguments
and expected tree. Leave the expected tree unset for invalid inputs. Test
both outcomes with the Tart reference suite before collecting results.

## Constraining a single operation

See [the policy experiment](POLICY.md) for the measured tradeoffs. These
profiles cover `matrix`, `packages`, `inventory` and `artifacts`. Each task has one ROOT
argument and can be completed with a single operation. Use the existing
arms for general scripts.

| Arm | Accepted response |
| --- | --- |
| `enforce` | One literal afdata command with the specified native shell wrapper |
| `repair` | Same initial script, plus at most one revision after policy rejection |
| `argv` | A JSON string array passed directly to the selected executable |
| `argv-repair` | Same initial array, plus at most one revision after policy rejection |

Only `set`, `collect`, `file list` and `file copy` with a small set of literal arguments
are admitted. The shell profiles require quoted ROOT paths. The array
profile runs with ROOT as its working directory and uses relative paths.
No shell interprets the array. The checker rejects unknown commands,
indirection, redirection and additional statements. It checks the response
shape. The CLI still validates the operation and the grader checks results.
This is a benchmark restriction for reviewed candidates on synthetic trees.
It provides no OS isolation, protection against concurrent changes or
permission boundary for untrusted code. Existing unrestricted arms still
execute reviewed scripts. No command on the host is disabled.

To test a direct shell command without an intermediate JSON plan, use
the same task and model with `guide`, `native` and `enforce`. The control
prompt includes the general safety guidance and its PATH excludes afdata.
Use the same manifest format as above. For the array profile, save
the exact response as `answer.json`. Review it before grading. Keep
malformed replies. A policy rejection records `blocked` on every case
without running the answer. If blocked in a repair arm, request one
revision using only the public prompt and diagnostic. Review it before
including it with the original.

```json
[
  {"script":"answer.json","revision":"revised.json","task":"packages","arm":"argv-repair","model":"example","repetition":1}
]
```

For accepted inputs omit the revision and keep the original outcome.
A grader failure on a hidden case never authorizes a repair. The report
matches the initial candidate and prompt digests between paired arms and
counts blocked scripts and revisions separately.


## Compare two versions of the same guidance

Pin each reference with `--skill FILE` on both `--prompts` and `--reviewed`. Use the same
task, arm, model, shell, repetition number and binary for each pair. Keep
the two batches in separate JSONL files. After reviewing and scoring the
candidates, compare them without executing the scripts again.

~~~sh
python3 benchmarks/scripts/run.py report after.jsonl --baseline before.jsonl
~~~

Each row shows passing cases, lines and script bytes before and after,
and names gained and lost cases. Size includes whitespace and line endings
in the final submitted file, including blocked candidates. The ordinary
report sums these as `lines_total` and `script_bytes_total`. Missing byte
counts from older trials produce `null` rather than a partial sum. A full pass requires the count to equal `cases`. A missing counterpart,
a changed executable within a pair or an incomplete successful lifecycle
invalidates the comparison. Keep the fixture revision fixed throughout a run.
When fixtures change, regrade both batches against the same revision.

See [guarded execution](GUARDED.md) for strict replay, prompt comparisons and limitations.

## Isolated reference checks and replay

See [results and limits](RELIABILITY.md). Run controllers from the project
root. Stage newly added source files first. The Linux and Windows bundles
use the working copies of tracked files, omit local Cargo configuration,
and include cached registry packages for the lockfile. No provider token
is required. Keep private material outside the source tree.

```sh
bash benchmarks/scripts/linux.sh
bash benchmarks/scripts/linux.sh --prompts > prompts.jsonl
python3 -I benchmarks/scripts/windows_vm.py --port 2222
```

The Linux controller selects Apple container on macOS, then Podman, then
Docker. The selected runtime must already work. The guest has no network
and is removed on exit. It uses an independent Python control for the
device tasks. Windows requires an existing trusted Windows VM, SSH and
SCP on localhost, Rust on PATH and outbound NuGet access for session-local
Python. The controller deletes its unique workspace on exit. Windows runs
trusted references only. The VM itself persists. Check the cleanup log
after an interruption. Only Linux accepts a reviewed Bash manifest, using the same format as Tart.
For example, run `bash benchmarks/scripts/linux.sh --reviewed reviewed.json`.
Use absolute paths when invoking the controller outside the project root.
The optional row field `skill` names a sibling Markdown file used for that
row's prompt digest. Use the same card at prompt export. Review every
script before packaging. The container receives no host mount or credentials.
Windows also verifies the three trusted PowerShell composition scripts
in `windows_composed.py`. It accepts no model submissions.

For a paired macOS replay, duplicate a reviewed `minimal` manifest entry,
adding `"normal_path": true` to one copy. Keep the original script, model,
repetition, task and reference. Use the existing Tart workflow. Compare
`minimal-normal-path` with `minimal`. This flag changes command availability
only. It cannot be combined with a strict guard. Use a separate manifest
when task sets differ. Prompt digests include the complete selected
reference. For old runs supply the exact archived excerpt, including
whitespace. Always compare hashes before attributing a change to execution.
