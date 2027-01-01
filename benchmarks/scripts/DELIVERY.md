# Static repair and frozen delivery

This page describes the original static-only experiment. Use the
[joint protocol](PAIRED.md) to combine two platform decisions, optionally
run a separate public example and score clean runs before probing tool use.

For static-only Bash comparisons register both arms, model, task, repetition and
budget before requesting scripts. Count missing, withheld and truncated
answers in the scheduled denominator. Reserve a separate ledger for them.
Never send fixtures, expected results or runtime diagnostics for repair.

Read the [test report in Chinese](delivery-report-zh.md) and the
[per-slot evidence](delivery-evidence.csv). The main comparison counts
all scheduled slots. Use the matched subsets to separate unequal submission
rates and differing exposure to revisions.

## Replay design

The evidence includes the
original model label and source hash, repair status, frozen size and
outcomes. See the [earlier six-route batch](COMPOSITION-AUDIT.md) for
generation settings. No new provider calls were made. We reused all 32
reviewed submissions from 36 scheduled slots. Three standard and one
minimal response could not be submitted. They count as undelivered.
Each submission faces 30 scenarios for its own task, including two
multi-step lifecycles. The [current suite](ASSESSMENT.md) has 90 distinct
scenarios across the three tasks.

The assistant edited the ten statically blocked answers once before
this replay. Two standard scripts were rewritten using Python. Eight
minimal scripts were revised using the Bash kit. Several share substantial
logic. These revisions are not independent answers from the original
models. The editor knew the task suite and earlier results. This is a
retrospective engineering exercise, not a blinded estimate of repair
success. The original questions include ambiguities about routing that
were clarified in later prompts. The grader's prompt metadata describes
the current prompt builder, not the historical text. No candidate was
changed in response to this evaluation.

## Gate

The ordinary arm has Bash, system programs and Python 3. Both arms use
nonempty UTF-8 source, LF line endings and a clean `bash -n` including
stderr. Bash versions can diagnose different syntax. The minimal arm also
uses the installed `afdata shell check` and the explicit command policy.
Bash syntax checks do not parse embedded languages. Normal command checks
cannot prove branches, dynamic arguments, helper initialization or safety.

Use the [reviewed workflow](README.md) with this manifest shape.

```json
[
  {"model":"example","task":"routing","arm":"guide","repetition":1,"script":"one.sh","delivery":"check"},
  {"model":"example","task":"routing","arm":"minimal","repetition":1,"script":"two.sh","delivery":"check"}
]
```

Run the static phase in each target guest. It emits diagnostics only and
does not execute submissions. The Linux controller also runs its trusted
harness checks. For a blocked answer, append a sibling filename to its
`repairs` array, then repeat the check with the original and the full
revision chain. Allow at most two distinct revisions per side. No further
changes after a clean check. Review each version for safety before sending
it to a guest. Preserve the initial source and revision hashes.

Before exposing fixtures, set every row's `delivery` to `run` and copy the
corresponding `receipt` into `freeze`. Use an identical manifest on both
systems when comparing portable scripts. A receipt binds the identity,
ordered source hashes and acceptance bit. It detects accidental changes,
not malicious controller edits. Independently retain the receipts and logs.
The guest rechecks the entire batch before launching any job. Blocked
rows have no execution score. Do not resubmit after execution.

```bash
bash benchmarks/scripts/linux.sh --reviewed reviewed.json
python3 -I benchmarks/scripts/tart_vm.py --afdata /path/to/guest-binary --reviewed reviewed.json
```

The minimal runtime combines the [two probes](ASSESSMENT.md). The private
PATH catches selected prohibited tools and records known CLI parser errors
even if stderr was suppressed. These are extra constraints for minimal.
The ordinary arm has no equivalent internal Python exception monitor.
Neither arm can prove a rejection happened for the intended reason.
A passing script must also perform all specified writes and retries.

## Engineering iterations

Each numbered change was tested with the preceding focused regressions
inside the disposable macOS build guest. The final Linux harness runs all
twenty together. These are development iterations, not model generations.

1. Reject native Bash syntax errors and emitted syntax diagnostics.
2. Reject empty, malformed, NUL-bearing and CRLF submissions under the LF policy.
3. Recognize quoted literal command names without treating arguments as commands.
4. Check forbidden path components, including a PowerShell path regression.
5. Follow environment assignments to the command.
6. Follow simple command and exec dispatch without treating lookups as execution.
7. Handle the option terminator on these dispatchers.
8. Keep redirect targets separate from command names.
9. Recognize leading numeric file descriptors.
10. Inspect commands in process substitutions.
11. Bound nesting and reject incomplete process substitutions.
12. Separate function declarations from invocations and inspect bodies.
13. Check quoted Bash 4 builtins for Bash 3.2 portability.
14. Follow standard PATH dispatch through command -p.
15. Combine denial and CLI auditing, retaining the original task outcome.
16. Enforce equal repair limits and reject repeated or post-pass versions.
17. Bind the receipt to all source versions and the submission identity.
18. Count wrong writes and timeouts at each lifecycle step.
19. Reject duplicate submissions and verify graded source hashes.
20. Require a clean batch freeze before the first candidate runs.
