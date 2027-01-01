# Paired Bash delivery on Linux and macOS

## Default experiment

Read the [model report](unix-model-report-zh.md), [settings](unix-model-settings.json)
and [redacted results](unix-model-evidence.csv). The [reference results](unix-report-zh.md)
and [per-task controls](unix-controls.csv) cover separately written scripts.

Each model route solves each [registered task](tasks.py) under each
condition. A repetition starts fresh. Model revisions, platforms and tests
of the same script are repeated observations of that answer.

| Arm | Candidate programs | Question |
| --- | --- | --- |
| `unix` | Bash builtins and [33 common utilities](profiles.py) | What can a portable script deliver with these utilities? |
| `unix_optional` | The same list plus afdata, with its skill | Does offering afdata and its guidance help? |
| `afdata_only` | Bash builtins and afdata | Which tasks can drop all other executables? |

Compare the first two arms by task, route and repetition. Report the last
arm separately. The optional arm can pass without using afdata. Record
adoption from the post-freeze audit. Distinguish plain text and file work
from structured document parsing. Neither guest exposes `jq` in these
conditions because it was available on only one base image. The result
cannot predict the performance of a system equipped with a JSON processor.

The harness runs on Python. Candidate scripts run under `/bin/bash` with
an explicit PATH. The two Unix arms use the same symlinks to each guest's
native utilities. A missing utility aborts setup. All three conditions
forbid Python and reject direct `python` and `python3` calls at preflight.
The baseline has no afdata on PATH, even though its grader uses the same
Bash checks. Check the source for absolute executables, PATH overrides,
dynamic dispatch and indirect interpreters before granting guest access.
Neither PATH nor the static checker provides containment.

The default plan uses every exported task (currently 25). They include
variants of the same core operation. Group results by task family. Use
these known tasks for regression and reserve unseen tasks for a fresh
blind estimate. Never send the model private inputs, generator code,
reference solutions, snapshots or private verdicts.

## Autonomous debugging pilot

The [Pi pilot](pi/README.md) runs one task with a live agent and mirrored
Linux and macOS tools. See the [Luna results](pi-luna-report-zh.md) for
observed fixes, budget stops and the final grades. The [guarded edit
experiment](set-adoption-report-zh.md) also compares the commands used
during successful writes. The [command policy pilot](pi-policy-report-zh.md)
compares instructions with two kinds of live refusal. Keep these runs
separate from the fixed-feedback totals.

## Earlier five-arm experiment

See the [historical report](paired-report-zh.md) and
[static-only delivery](DELIVERY.md). To reconstruct the old matrix,
select `--tasks revise catalog distribute capacity --arms guide optional required minimal hybrid`.
The old profiles and results stay separate from the new comparison.

| Arm | Programs on PATH | Instruction |
| --- | --- | --- |
| guide | Guest system programs, including Python 3 | General advice only |
| optional | System programs plus afdata | May use afdata, with skill |
| required | Same as optional | Use afdata for supported operations |
| minimal | afdata only | Same requirement, shell builtins for control |
| hybrid | afdata and a link to the same system python3 | Same requirement, calculations and control allowed |

The evaluator launches every script with `/bin/bash` from outside ROOT.
Minimal and hybrid differ only in the interpreter, the prompt describing
it and the matching command policy. Bash cannot discover a subprocess
inside Python, so only minimal needs a literal afdata invocation at
preflight. Use the independent runtime audit for adoption in all tool arms.

Export task text through the guest. Keep the model separate from guest and repository access.

## Prepare

Use the [guest setup](README.md) with a stopped Tart base and the same
reviewed macOS binary throughout. Record the base and Linux image identities.
Use fresh private directories outside the source bundle. Keep all prompts,
responses, manifests and logs there. The only files intended for publication
are reviewed summaries and the redacted CSV. Never commit a credential.

Run these entry points from the repository root. `D` is a fresh directory,
`BIN` a macOS executable, and `KEY_FILE` an owner-only file outside `D`.
Provide `routes.json` as an object mapping route names to request settings.
For instance an entry can contain `model`, `reasoning` and `provider`.
Pin provider, quantization and fallback policy when comparing routes.

```sh
python3 -I benchmarks/scripts/paired_refs.py "$D/controls"
bash benchmarks/scripts/linux.sh --reviewed "$D/controls/references.json" > "$D/controls/check-linux.jsonl"
python3 -I benchmarks/scripts/tart_vm.py --afdata "$BIN" --reviewed "$D/controls/references.json" > "$D/controls/check-mac.jsonl"
python3 -I benchmarks/scripts/joint.py "$D/controls/references.json" "$D/controls/check-linux.jsonl" "$D/controls/check-mac.jsonl" "$D/controls/frozen.json"
bash benchmarks/scripts/linux.sh --reviewed "$D/controls/frozen.json" > "$D/controls/run-linux.jsonl"
python3 -I benchmarks/scripts/tart_vm.py --afdata "$BIN" --reviewed "$D/controls/frozen.json" > "$D/controls/run-mac.jsonl"
bash benchmarks/scripts/linux.sh --prompts > "$D/prompts.jsonl"
python3 -I benchmarks/scripts/sample_openrouter.py "$D" --routes "$D/routes.json" --seed 357901 --tokens 12000 --repetitions 1
```

The published run uses the `routes` object in [the settings](unix-model-settings.json)
as its routes file. The seed controls job order. Provider generation is stochastic.
Keep the hashes from planning and record subsequent changes separately. The only
grader fix during this run concerned a permission error while inspecting output.
The [model report](unix-model-report-zh.md) documents the affected replay.

The positive controls use one trusted afdata solution per task in both
tool arms. [Six Unix scripts](unix_refs.py) cover the tasks with plain
file inputs. The other nineteen baseline tasks are unmeasured by these
controls. Select a single arm with `--arm unix`, `--arm unix_optional` or
`--arm afdata_only`. These checks exercise setup and scoring. Never count
them as model answers. Use `paired_refs.py "$D/legacy" --legacy` for the
earlier Python controls.

For the historical matrix include `--previous` to add a minimal condition using
`previous.md`. For a separate guidance trial use a new directory, the same
prompt export and `--alternate --arms optional required minimal hybrid`.
The replacement text comes from `alternate.md`. Preserve the exact source
revision and the original skill when replaying the current condition.
The [settings and tool inventory](paired-settings.json) include the three
exact guidance texts. The earlier minimal control used the unmodified
skill from revision `cc4d717b7`. Use the first text for a historical
baseline export or substitute a saved text with `--alternate` in a
fresh experiment. The installed skill can change between experiments.

Check the plan and budget before sampling. With six routes and one repetition,
25 tasks in three arms schedule 450 initial answers. Planning without a key
makes no requests. Each initial answer starts a fresh conversation.
The sampler preserves recorded failures and resumes only
missing records. It unwraps a single whole-response code fence. Incomplete
answers, empty source and ambiguous extra fences cannot be submitted.

```sh
python3 -I benchmarks/scripts/sample_openrouter.py "$D" --resume "$D/plan.json" --key-file "$KEY_FILE"
```

## Check and revise

Review every candidate as untrusted text. In `reviewed.json` map each
script's job ID to its exact SHA-256 or the string `withheld`. Record the
reason separately. Never run a candidate on the host. Use separate guests
for different trust domains. The trusted controller prepares inputs and
validates the returned receipts. It never executes a candidate.

The optional [source inventory](review_source.py) uses `shfmt` to list
commands, functions and redirections without invoking the scripts.
Check the original code for computed arguments, unsafe execution,
writes outside the trial, broad cleanup and incomplete parses. The
inventory never approves a response. Run it on each new plan.

```sh
python3 -I benchmarks/scripts/review_source.py "$D/plan.json" > "$D/inventory.jsonl"
```

```sh
python3 -I benchmarks/scripts/campaign.py submit "$D" "$D/check.json" --reviewed "$D/reviewed.json"
bash benchmarks/scripts/linux.sh --reviewed "$D/check.json" > "$D/check-linux.jsonl"
python3 -I benchmarks/scripts/tart_vm.py --afdata "$BIN" --reviewed "$D/check.json" > "$D/check-mac.jsonl"
python3 -I benchmarks/scripts/joint.py "$D/check.json" "$D/check-linux.jsonl" "$D/check-mac.jsonl" "$D/first.json"
python3 -I benchmarks/scripts/campaign.py revisions "$D" "$D/repair.json" --frozen "$D/first.json"
```

Each script must pass encoding, Bash syntax and the applicable command
checks. With `public` feedback the default arms then run an independent
positive example, a second invocation on its output, and an invalid input
under a relative root. A failed first write skips its dependent repeat.
[Public examples](paired.py) are separate from all scored cases. A failed
check reports the example, expected action, exit status, change verdict
and available parser diagnostics. The controller never sends arbitrary
candidate output back to the model.

Allow up to ten distinct submissions per default arm, including the initial
script. Pass the original task, all earlier reviewed scripts and both sets
of public diagnostics to the same model route on each revision. Stop when
both platforms accept the same bytes, or at the limit. Repeated, withheld
and incomplete generations consume an attempt and end that chain. An
answer with no initial script remains in the planned denominator. This
loop supports reviewed script submissions. It has no interactive shell,
model-created fixtures or cumulative token and wall-clock enforcement.

The historical arms keep their single positive example and two-repair
ceiling. The published comparison allowed one repair. Select
`--feedback static` consistently on controller and export steps to omit
public execution.

```sh
python3 -I benchmarks/scripts/sample_openrouter.py "$D" --resume "$D/repair.json" --key-file "$KEY_FILE"
```

Review the corrections into `repair-reviewed.json` using the same rule.

```sh
python3 -I benchmarks/scripts/campaign.py submit "$D" "$D/check1.json" --plan repair.json --reviewed "$D/repair-reviewed.json" --frozen "$D/first.json"
bash benchmarks/scripts/linux.sh --reviewed "$D/check1.json" > "$D/check1-linux.jsonl"
python3 -I benchmarks/scripts/tart_vm.py --afdata "$BIN" --reviewed "$D/check1.json" > "$D/check1-mac.jsonl"
python3 -I benchmarks/scripts/joint.py "$D/check1.json" "$D/check1-linux.jsonl" "$D/check1-mac.jsonl" "$D/second.json"
```

If no new script qualifies, skip that guest round and omit `--repaired`.
For further revisions, use `campaign.py freeze` as below to merge the
previous full batch with the latest changed rows, without `--replay-initial`.
Use that combined manifest as `--frozen` in the next round. Keep the
original `plan.json` for `revisions` and `freeze`. Use each generated repair
plan only for sampling and `submit`. Give each round distinct output files.
Run the private evaluation only after the entire session is over.

For larger runs, a batch can contain unrelated submissions at different
attempt numbers. Keep at most one version of each answer per batch.
Use `joint.py` on each pair of platform logs. Pass every resulting batch
to [combine_checks.py](combine_checks.py) exactly once to reconstruct the
latest submissions. It verifies each history prefix and rejects missing,
divergent and duplicate attempts. Use the combined file as `--frozen`
in the final freeze and supply the union of the initial review records.
Each request, source digest and review still belongs to one original slot.

```sh
python3 -I benchmarks/scripts/combine_checks.py "$D/combined.json" "$D/first.json" "$D/second.json"
```

## Freeze, score and audit

```sh
python3 -I benchmarks/scripts/campaign.py freeze "$D" "$D/frozen.json" --frozen "$D/first.json" --repaired "$D/second.json" --reviewed "$D/reviewed.json" --replay-initial
bash benchmarks/scripts/linux.sh --reviewed "$D/frozen.json" > "$D/run-linux.jsonl"
python3 -I benchmarks/scripts/tart_vm.py --afdata "$BIN" --reviewed "$D/frozen.json" > "$D/run-mac.jsonl"
python3 -I benchmarks/scripts/paired_evidence.py "$D" > "$D/evidence.csv"
```

[joint_report.py](joint_report.py) checks that both platforms have the same
slots and that all compared arms have identical route, task, card and
repetition coverage. Use it on the default matrix. It counts a wrong
write on either platform once per script. Each model request and token
count appears once. The attempt columns measure completed deliveries by
that point under the first-acceptance rule. Earlier rejected versions
receive no delivery credit. A zero reported cost can reflect separate
provider billing.

```sh
python3 -I benchmarks/scripts/joint_report.py "$D/evidence.csv" > "$D/summary.json"
python3 -I benchmarks/scripts/joint_report.py "$D/evidence.csv" --tasks artifacts catalog copy inventory replace revise > "$D/files.json"
```

Use `--frozen "$D/combined.json"` alone when merging all check batches.
The published run omitted `--replay-initial`. It reports when a script
first qualified for delivery. `checks` counts jointly checked versions,
including each reviewed initial submission once.

The receipt binds ordered checks, source, prompt, platform and executable
identity. It detects inconsistent records under a trusted controller.
`--replay-initial` also scores reviewed initial rejections after freezing,
where executable. A syntax block has no raw score. No raw replay can
promote a submission. The clean run determines task success. A separate
probe records command categories and status codes and adds denial stubs
to the restricted arms. A successful target command during a correct write
is evidence of use. It cannot establish which process wrote individual bytes.

For each task with a [defined target](paired_evidence.py), `audit_write_steps`
counts reached steps that require a change. `audit_target_on_write` counts a
step once if the probe sees a successful target operation, a changed tree
and a passing verdict. A document update credits `set`, `edit` or `plan apply`.
Reading a field, printing help and replacing literal text do not satisfy that
criterion. Commands on unchanged inputs and rejections remain in `audit_calls`.
Inspect the submitted source and compare clean and probe verdicts for discrepancies.

The joint summary counts fully passing submissions with measurable writes on
both platforms in `target_audited_complete`. Its subset `target_covered_complete`
requires all such steps to have coverage on each platform. Missing historical
measurements, tasks without defined targets and read-only runs have no coverage
estimate. Do not use all scheduled submissions as the denominator for this rate.

Count every planned answer once. Require every scenario and reached retry
on both platforms for joint completion. Report writes, valid unchanged
inputs, rejections, unattempted steps, errors after changing files and
incorrect zero exits separately. Pair scores refer to first invocations.
A nonzero exit alone cannot identify a reason. Signal exits, timeouts and
statuses 126 and 127 cannot earn rejection credit. The snapshot includes
empty directories and the surrounding per-case workspace. If execution leaves a file or directory unreadable, its path is marked
unreadable in the final snapshot. The grader still aborts on permission
errors while preparing the initial snapshot. It cannot see reads, a change undone before exit or arbitrary writes elsewhere.

## Independent probe replay

To check instrumentation changes after a campaign, replay **all** accepted
tool submissions in new guests. The controller checks the frozen digest
before transport. The exporter matches the script, prompt, platform, tool
binary and scenario list before using the new audit records. Check the
first raw probe row for the system tool inventory. Task scores, rejected
submissions and revision decisions remain unchanged.

```sh
python3 -I benchmarks/scripts/campaign.py probe "$D" "$D/probe.json" --frozen "$D/frozen.json"
bash benchmarks/scripts/linux.sh --reviewed "$D/probe.json" > "$D/probe-linux.jsonl"
python3 -I benchmarks/scripts/tart_vm.py --afdata "$BIN" --reviewed "$D/probe.json" > "$D/probe-mac.jsonl"
python3 -I benchmarks/scripts/paired_evidence.py "$D" --probe > "$D/evidence.csv"
```
