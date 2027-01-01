# One task with Pi Coding Agent

Pi runs on the controller. The original and policy arms give the model the
task, program list and common instructions, including the complete skill
when afdata is present. The discovery arms below omit both from the user prompt. Each
arm starts an independent in-memory session with a fresh offline Linux
container and a fresh offline Tart clone. Both guests receive every tool
operation. Bash shows separate outputs and exit statuses. Read and edit
require identical contents. No grader files, model credentials, repository
mounts, user extensions or session history are provided to the workspaces.

The controller uses Python to transport operations. The candidate has the
[paired Bash tool list](../profiles.py). PATH is an experimental control.
An unrestricted shell can still address system binaries directly, so check
the trace and source before counting a result. The isolated guests contain
the shell. Use a clean Tart base without personal files.

Before contacting the model, each run checks that `mktemp` and `mktemp -d`
work on both platforms. macOS may use the guest's native temporary directory
even with `TMPDIR` set. The sandbox allows writes there, in the guest workspace
and to `/dev/null`. The per-case file comparison covers the workspace. It
cannot detect leftovers in the system temporary directory of the disposable VM.

## Run one pair

Start at the repository root with the [guest prerequisites](../README.md).
Use a new private directory `D` outside the source bundle, a reviewed macOS
executable `BIN` and a private OpenRouter credential file `KEY_FILE`. Keep
the SDK, logs and generated scripts local. The preflight checks Pi bindings
and the smoke test checks both guests. Neither sends a model request.

```sh
npm install --prefix "$D/sdk" --no-fund --no-audit --ignore-scripts --save-exact @earendil-works/pi-coding-agent@1.12.0
bash benchmarks/scripts/linux.sh --export-binary > "$D/afdata-linux"
bash benchmarks/scripts/pi/run.sh --sdk "$D/sdk" --preflight
bash benchmarks/scripts/pi/run.sh --sdk "$D/sdk" --smoke --task matrix --linux "$D/afdata-linux" --mac "$BIN" --out "$D/smoke"
```

The next command uses the paid route `openai/gpt-6-luna`. Specify `--arm unix`
or `--arm unix_optional` to run just that arm. Use a new output directory for
each invocation. The model chooses its own examples and decides when to stop.
To test a wording change, pass `--clarification "..."` in a separate run.
Both arms receive the same extra public text. Keep the original results and
pin the new agent prompt hash. Never put private examples or grading feedback
in a clarification.

```sh
bash benchmarks/scripts/pi/run.sh --sdk "$D/sdk" --run --task matrix --linux "$D/afdata-linux" --mac "$BIN" --out "$D/pair" --key-file "$KEY_FILE" 2> "$D/pi.log"
```

Inspect the tool traces and the saved scripts as text. After review, send
only the saved candidates to the standard graders in new guests.

```sh
bash benchmarks/scripts/linux.sh --reviewed "$D/pair/review.json" > "$D/linux.jsonl"
python3 -I benchmarks/scripts/tart_vm.py --afdata "$BIN" --reviewed "$D/pair/review.json" > "$D/mac.jsonl"
```

## Remind Pi during a task

For an independent `--arm portable_afdata` trial, add `--reminder each` to
`--run`. Use `--reminder once` to send the same note on the first request
alone. `--reminder example` appends a two-field pipeline to the note on
every request. Omit the option for the original study. Check the installed SDK
without a key or any paid calls with the following command.

```sh
bash benchmarks/scripts/pi/run.sh --sdk "$D/sdk" --preflight --arm portable_afdata --reminder each
```

Pi keeps the usual system guide and the same user task. The
[request hook](agent.mjs) appends a temporary system message to the outgoing
OpenRouter chat payload after the latest user message or batch of tool
results. Pi stores no extra message in its history. Each model request
gets at most one note, including the allowed continuation after truncation.
The note uses part of the existing token budget. It never blocks a program,
adds a user turn or launches a second model. Logs record a request number
and a boolean for each payload. These describe what the client sent.
Providers can apply different chat templates.

The [Terminal-Bench comparison](../portable/terminal/reminders/README.md)
uses the same option. Keep these trials separate when scoring discovery
or the original portable study.

## Compare command policies

The default run still pairs `unix` and `unix_optional`. For the
[command policy experiment](../pi-policy-report-zh.md), specify one arm per
invocation of the same pilot. Use a fresh output directory and log each time.

| Arm | Wording | Private PATH | Feedback on a disabled call |
| --- | --- | --- | --- |
| `unix_optional` | May use afdata | Common utilities and afdata | No disabled calls |
| `unix_required` | Use afdata for supported operations | Same as optional | No disabled calls |
| `unix_deny` | Same as required | Replace selected programs with refusal scripts | Error code and command name |
| `unix_guided` | Same as required | Same as deny | Same error plus alternative help commands |

`unix_required` tests the instruction alone. The last three prompts must
be byte-identical for a given task. Both enforced arms use the same
[program list](../profiles.py) during live experimentation and final grading.
They replace `awk`, `sed`, `grep`, `find`, `sort`, `uniq` and `cp` in a private
guest directory. For each name the installer creates either a new refusal
script or a link to the native utility. It never overwrites an existing link.
The controller never modifies the host PATH.

Test each policy without a model request. To use the paid route, change
`--smoke` to `--run`, add `--key-file "$KEY_FILE"` and use a new `--out`.

```sh
bash benchmarks/scripts/pi/run.sh --sdk "$D/sdk" --smoke --arm unix_deny --task matrix --linux "$D/afdata-linux" --mac "$BIN" --out "$D/deny-smoke"
bash benchmarks/scripts/pi/run.sh --sdk "$D/sdk" --smoke --arm unix_guided --task matrix --linux "$D/afdata-linux" --mac "$BIN" --out "$D/guided-smoke"
```

[The wrapper](../deny-tool.sh) sends a fixed error over file descriptor 9
and stops the current shell process group. The worker reports status 126
and a structured `denial` to Pi even when stderr was redirected. Suggestions
come from the command name alone. The error never contains supplied arguments.
The normal tool transcript still contains agent inputs and output. Keep it private.

Pi can try again. Files written before an interception remain in the workspace.
Check whether it occurred while preparing examples, inspecting results or
running the actual candidate. Count one blocked tool request across the two
guests, and retain disagreements. A subsequent successful Bash call alone
does not establish recovery.

In the two enforced arms, the grader also checks for a literal afdata
command and rejects direct use of disabled commands before starting the
script. Untested branches can therefore prevent delivery. A PATH override
cannot prevent hand-written parsers, computed absolute paths or arbitrary
Bash builtins. Check real operation coverage on successful writes separately.

## Test discovery in a fresh session

All discovery arms provide Bash, the same 33 utilities and afdata. The user prompt
mentions only PATH and excludes Python. All arms offer the same four Pi
tools. Only the inventory arm changes the Bash tool description. No arm
requires afdata or intercepts Unix commands.

| Arm | Initial skill visibility |
| --- | --- |
| `path_only` | Empty Pi skill directory |
| `skill_current` | Original [skill](fixtures/discovery-skill.txt) from the first study |
| `skill_specific` | Same original body with the task-oriented description in [the pilot](pilot.py) |
| `skill_guarded` | [Frozen follow-up skill](fixtures/guarded-skill.txt) with that same description and revised instructions |
| `skill_inventory` | Same follow-up skill plus a sorted list of all PATH programs in the Bash tool description |
| `skill_prompt` | Same follow-up skill plus [short operating instructions](data-tools.md) in Pi's system prompt |
| `skill_example` | Same system instructions followed by [one executable example](data-example.md) |

The main cards match the hashes in the published session tables. Additional
references and the CLI come from the checkout. Use the original study
revision to reproduce those dependencies.
The skill arms use the standard Pi resource loader in an isolated user directory.
The read tool serves an immutable snapshot of just the installed skill files
on demand. Shell and workspace operations still go to the two offline guests.
Pi advertises the shared guest working directory. The controller checks that
the path points to the actual workspace on each guest, including macOS where
`/tmp` resolves to `/private/tmp`. Skill files stay in the separate Pi home.
The checkout name can reveal the command in Pi's own documentation paths.
Use the pilot's neutral package path and verify the effective system prompt.
The offline preflight loads the skill through the actual Pi read tool. A live
session starts with no such read. Keep the system prompt, user prompt and
tool transcripts private.

Run the [guest reference checks](../checks.py) with `bash benchmarks/scripts/linux.sh`
and `python3 -I benchmarks/scripts/tart_vm.py --afdata "$BIN" --references`
before paid calls. Use the same binaries for all agents, including the binary
exported from this revision for Linux. Replace ARM, TASK and REP for each run.

```sh
bash benchmarks/scripts/pi/run.sh --sdk "$D/sdk" --preflight --arm "$ARM"
bash benchmarks/scripts/pi/run.sh --sdk "$D/sdk" --run --arm "$ARM" --task "$TASK" --repetition "$REP" --linux "$D/afdata-linux" --mac "$BIN" --key-file "$KEY_FILE" --out "$D/run-$TASK-$ARM-$REP" > "$D/run-$TASK-$ARM-$REP.log" 2>&1
```

The [first study](../pi-discovery-report-zh.md) uses the first three arms,
with two independently started sessions per arm on each of three
[tasks](../tasks.py). `ensure_alerts` and `start_alerts` differ only
in whether a true flag must succeed or fail. Seven required changes each have
a same-directory replay. The other eight inputs include a pre-existing true
value. `join_parts` is an ordinary binary concatenation task with no expected
document operation. Keep all 18 slots. Only repeat infrastructure failures
before the first model response, retaining the failed launch log. Count a
budget snapshot separately from a submission.

The [follow-up](../pi-guarded-report-zh.md) uses only `skill_specific` and
`skill_guarded`. Run each twice on each of three fresh tasks, keeping all 12
slots. A JSON integer update (`ensure_limit`) must succeed on repeat. A YAML
boolean transition (`stop_capture`) must fail on repeat. For these two tasks,
measure how often a correct update needs only one afdata invocation. In
`select_zone` the profile determines the output or skips the update entirely,
even with an absent or broken destination. Check this branch separately.
Both arms use the same reference files and CLI. Only the installed main
skill body changes. Never show the task fixtures or reference scripts to Pi.

The separate inventory probe uses one new `skill_inventory` session per
follow-up task. Both guests must expose exactly the expected program names
before Pi starts. The controller appends that complete list to the Bash
description. It does not rank programs by relevance. Alphabetical order puts
afdata first. Keep these three observations separate from the body comparison.

Score each script on both systems in fresh guests. Separately measure skill
reads, command exploration, successful document operations on required writes,
false success, wrong changes, refusals and cost. A skill read is optional.
An ordinary solution can succeed without afdata. Include both in the totals.
Treat the two related tasks and two platforms as dependent observations.

After inspecting the source and tool traces, combine only reviewed directories.
Each directory must have an adjacent log with the same basename and a `.log`
extension. Use fresh paths and only the intended sessions, without smoke tests
or failed launches. The following example uses a private subdirectory named
`discovery` containing only `run-*/` directories and their logs.

```sh
python3 -I -B benchmarks/scripts/pi/discovery.py prepare "$D/score" "$D"/discovery/run-*/
bash benchmarks/scripts/linux.sh --reviewed "$D/score/review.json" > "$D/linux.jsonl"
python3 -I benchmarks/scripts/tart_vm.py --afdata "$BIN" --reviewed "$D/score/review.json" > "$D/mac.jsonl"
python3 -I -B benchmarks/scripts/pi/discovery.py report "$D/score" "$D/linux.jsonl" "$D/mac.jsonl"
```

New discovery runs record `trial.json` before prompting the model. Include
the directory even if the model stopped without exporting a script. The
exporter checks the receipt and Pi's terminal event. A failure to start a
guest before contacting the model has no receipt. Retain its log separately.
For older runs with `stopReason=length` and no exported script, exclude
that directory from the positional arguments to `prepare` and append
`--truncated "$DIR" "$TASK" "$ARM" "$REP"` for each such slot. The exporter
checks the Pi log, actual prompt and skill visibility. It retains the slot and
usage in `sessions.csv` without inventing a script or platform scores. Count
it as undelivered, even if an exploratory retry succeeds.

[The exporter](discovery.py) checks the user prompt, skill visibility,
the shared body or description for each comparison, binary and submission
hashes, and clean versus audited results.
Keep the same source tree throughout the study. `sessions.csv` reports the first
successful skill read, document help and script write as one-based controller
request indices. These include file access checks. Help requires a complete
help event for the same `set`, `edit` or `plan apply` command on both platforms.
Missing values mean no observation. The TOML `failed_cases` entries in
`evidence.csv` use the same case names as the frozen fixtures.
`other_tokens` is the cumulative Pi total less the logged input, cache reads and
output. Do not infer a bill from this remainder.

`evidence.csv` records case totals and individual calls, including repeated
execution. `audit_write_calls` counts all observed afdata calls on steps
that require a change, including failed attempts. `audit_single_call_writes`
counts steps with exactly one observed invocation, a successful target
operation and the correct change. It cannot detect work done in Bash or
another utility. An empty target metric means no target operation was defined.
For each document task a third guest replay makes the probe reject
the [target operations](../paired_evidence.py) before execution. Count a
required-write step only when the injected refusal actually ran. A safe
rejection has a nonzero script status, an unchanged workspace and no execution
error. The synthetic failure never contributes to the normal score.
The probe observes only invocations through the guest PATH and cannot prove
the source of every byte. Keep the logs and submission files private.

## Interpret the results

Keep budget stops separate from completed submissions. The pilot aborts
after 10 minutes or upon observing more than 50 tool starts, 40 model
turns or 1,200,000 cumulative Pi tokens per arm. A response can cross the
threshold. Cached context counts again each turn. Use `--token-limit 240000`
to reproduce the initial pilot budget. `outcome` records whether the agent
finished or hit a limit. A saved file at the limit is a diagnostic snapshot.

Each `review.json` lists a clean replay for each submission and a separate
`audit_cli` replay for each tool arm. Tasks with [extra cases](../tasks.py)
repeat these replays with `diagnostic` set to true. Select the clean original
rows to score task completion. Keep the extra cases separate. Compare platform,
script and binary digests, scenario names and verdicts before using a probe.
On different platforms only the script must be byte-identical.

Use `calls` and `audit_counts` to distinguish data reads from [operations
during correct writes](../PAIRED.md#freeze-score-and-audit). The saved `.txt`
and manifest field `agent_prompt_sha256` identify the actual Pi prompt.
The grader's `prompt_sha256` identifies its canonical script-only prompt.
This pilot has no public gate or feedback from hidden tests. Keep its
measurements separate from the [fixed-feedback experiment](../PAIRED.md).

## Compare system instructions across models

All three conditions in the [prompt study](../pi-prompt-plan.csv) install
the same skill. `skill_guarded` exposes the usual name and description.
`skill_inventory` also shows every program in the Bash tool definition.
`--inventory-offset N` rotates the sorted inventory left by N places.
`skill_prompt` instead appends [this text](data-tools.md) once to the
system prompt, even if the agent never opens the skill. The user request
and the available programs remain identical. None of these arms blocks
other commands or checks for a required command name in a submission.

Use one fresh output directory per plan row. Set `MODEL` to the full
OpenRouter model ID, `OFFSET` to the recorded offset, and `ARM`, `TASK`
and `REP` from that row. Use the same SDK, guest binaries and limits
throughout a comparison. The pilot supports text models with tool calls,
using a 262,144-token context setting and an 8,192-token reply limit.
Providers can apply different reasoning and caching policies.

The [report](../pi-prompt-report-zh.md) keeps the three complete model
groups together and lists partial groups separately. For a practical trial
in a fresh agent, append [the short instructions](data-tools.md) to its
system prompt. To try the example condition, add a blank line and then
[the conditional edit example](data-example.md). This is the exact order
used by `skill_example`. Keep the user's task unchanged.

```sh
bash benchmarks/scripts/pi/run.sh --sdk "$D/sdk" --preflight --model "$MODEL" --arm "$ARM" --inventory-offset "$OFFSET" --continue-on-length
bash benchmarks/scripts/pi/run.sh --sdk "$D/sdk" --run --model "$MODEL" --arm "$ARM" --inventory-offset "$OFFSET" --continue-on-length --task "$TASK" --repetition "$REP" --linux "$D/afdata-linux" --mac "$BIN" --key-file "$KEY_FILE" --out "$OUT" > "$OUT.log" 2>&1
```

Review the traces and saved files before assembling the manifest. Use
`discovery.py prepare` as above with `--plan benchmarks/scripts/pi-prompt-plan.csv`
and all the reviewed directories. It rejects extra, missing or repeated
slots, changes in prompt text for one task, and incorrect inventory positions
or budget settings. The report checks model IDs and compares the live
binary hashes with the two independent replays.

If there are no scripts, skip both replays and run `discovery.py report`
with just the score directory. In this case there is no `evidence.csv`.
`budget_limit` records the resource Pi ran out of. `bash_requests` counts
requests to the guest shell, including failed commands. Zero means the
agent never tried a script using Bash. `first_document_result`
is the first Bash request where both outputs contain the same completed
`document_set`, `document_edited` or `batch_applied` result code. The output
can be suppressed or printed by the script. A first script write counts
only a successful Pi write request to `solution.sh`. These observations
help reconstruct the session. Only the independent replays score adoption.

`joint.csv` has one row per model, task, arm and repetition. `script_pass`
shows whether an available file passed on both platforms, including budget
snapshots. `joint_pass` additionally requires an on-time submission.
`joint_adoption` also requires a successful target operation on every
necessary change on both platforms. It is blank for the ordinary binary
concatenation control. Use every assigned slot for completion rates.

### Reproduce the separate probes

The [main scores](../pi-prompt-results/main/joint.csv) use all 27 plan rows.
The follow-ups use fresh directories, the same limits and a separate
`prepare` and `report` per group without the main `--plan`. Keep their
results separate even where model, task, arm and repetition are identical.

- [Extra trials](../pi-prompt-results/extra/joint.csv) include the six
  document rows started with `mistralai/mistral-large-2512` before the
  model change. Use the corresponding Gemma rows for the inventory offsets.
  The other three rows use `skill_example` with `google/gemma-4-31b-it`
  on `stop_capture` and `select_zone`, and `openai/gpt-6-luna` on `stop_capture`.
- [Clarified trials](../pi-prompt-results/clarified/joint.csv) use
  `openai/gpt-6-luna` on `stop_capture` with `skill_prompt` and `skill_example`.
  Both add `--clarification "In recording.yaml, capture is a field inside the top-level audio mapping. The dot in audio.capture indicates nesting."`

The saved results predate the guest working directory correction and the
updated `get --help` text. Use the same build for live calls and both
replays of each new study. Record new hashes for a changed CLI.

### Continue after a response is cut short

The historical studies and inventory probe use the default limit of 8,192
output tokens per response with no extra follow-up. For a new study, enable
`--continue-on-length` consistently across arms. A terminal truncated
assistant response then permits one neutral prompt to check progress and
continue in smaller steps. Pi retains its session and workspaces. The clock,
tool, turn and cumulative token limits keep running. The controller never
executes fragments or supplies test results. A second truncation at the end
of the follow-up remains an incomplete submission. `length_stops` counts
all truncated model responses. `continuations` counts controller follow-ups.

The offline preflight exercises the actual Pi session with a simulated
response stream and no external requests. It checks the Bash description
in the model request, successful recovery, repeated truncation, exhausted
budget and normal completion.

```sh
bash benchmarks/scripts/pi/run.sh --sdk "$D/sdk" --preflight --arm skill_guarded --continue-on-length
bash benchmarks/scripts/pi/run.sh --sdk "$D/sdk" --preflight --arm skill_inventory --continue-on-length
```
