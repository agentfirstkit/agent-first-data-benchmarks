# Can preflight prevent mistakes without stopping useful work?

We replayed the same 16 minimal-PATH scripts twice. Requiring strict
execution blocked all 16, including six working solutions. It also
prevented ten cases of writes followed by failure. A caller migrating
existing scripts needs to regenerate or review them first.

One example shows why the caller must validate the whole job. Qwen FP4
returned a settings edit followed by three unrelated examples. Line two
used an unbound positional argument. The diagnostic identified line two
and the first edit never ran. A valid command that writes the wrong file
can still pass preflight. Runtime failures do not roll back earlier writes.

## Original experiment at d75812650

We used the [four hosted configurations](TOOLS.md) and the same inventory,
literal replacement, boolean settings and paged report tasks. The ordinary
row is the previous offline guest score. The minimal rows reuse the same
answers in a fresh guest with the new binary. The strict rows are new
OpenRouter samples with one response per task and configuration, no repair.
The provider and precision pairs were ModelRun FP4 (DeepSeek), NextBit
INT4 (Gemma), Darkbloom FP4 and SiliconFlow FP8 (Qwen). One first-round
SiliconFlow replacement stream ended with a provider error after two
characters. We excluded that incomplete response and show matched results
separately.

Both rounds gave the model examples for the four operations. A used a
list. B used [the task table](prompts/guarded-b.md)
and explicitly asked for just the requested operation. Both exposed the
task families, so this measures guided use. These are small exploratory
samples. A change in guidance, script length or model routing cannot be
isolated as the cause of a score difference.

Every script was evaluated inside a disposable offline macOS 26.6.2
Tart clone. A script passes only if every case passes. On invalid inputs
a refusal with an unchanged tree can be correct. Blocking always fails,
including on invalid inputs. The valid-input column counts completed work.
Bytes and lines are totals over candidate scripts before execution.

| Generation and execution | Scripts passed | Cases passed | Valid inputs passed | Blocked scripts | Changed on failure (cases) | Lines | Bytes |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Ordinary tools, historical | 3/16 | 128/200 | 26/96 | 1 | 0 | 2,004 | 53,737 |
| Minimal PATH, Bash | 6/16 | 145/200 | 41/96 | 0 | 10 | 963 | 29,698 |
| Same minimal answers, strict | 0/16 | 0/200 | 0/96 | 16 | 0 | 963 | 29,698 |
| Strict A | 7/15 | 152/190 | 63/90 | 2 | 0 | 19 | 1,872 |
| Strict B, matched | 8/15 | 115/190 | 56/90 | 5 | 0 | 15 | 1,626 |
| Strict B, all | 8/16 | 115/200 | 56/96 | 6 | 0 | 16 | 1,699 |

| Configuration | A fully passed | B fully passed |
| --- | --- | --- |
| DeepSeek FP4 | inventory, replace, settings | inventory, replace, settings |
| Gemma INT4 | inventory | inventory, settings |
| Qwen FP4 | inventory, replace | inventory |
| Qwen FP8 | inventory (replace missing) | inventory, settings |

B produced shorter scripts and one more complete solution on matched
tasks, but fewer passing cases. Three B answers used unbound names such
as `$ROOT` instead of positional arguments. In contrast, A explicitly
mapped each position. The matched prompt totals were 36,474 bytes for A
and 36,399 for B. The script savings did not require a longer prompt.

No strict answer solved the paged report. The task describes the wire
field as `data.rows`. At that revision decoding removed the envelope, so
`--items` required `/rows`. An incorrect yet syntactically legal pointer
can pass the script check and fail on every nonempty payload. This also
explains how a broken report can pass many negative cases. A useful next
experiment would provide a sample event and let the model inspect the
decoded payload before submitting the script.

## Replay

Use the [Tart controller](README.md) with reviewed sibling files. A
minimal replay pair has these two entries in the JSON manifest.

```json
[
  {"model":"sample","task":"inventory","arm":"minimal","repetition":1,"script":"job.sh"},
  {"model":"sample","task":"inventory","arm":"minimal","repetition":1,"script":"job.sh","guard":true}
]
```

Use `"arm":"strict"` for new guarded generations. This selects the short
card and always enforces preflight. Supply
`--guarded-card benchmarks/scripts/prompts/guarded-a.md` for [A](prompts/guarded-a.md).
Use `--guarded-card benchmarks/scripts/prompts/guarded-b.md` for B. Keep rounds in separate files and
compare only matched samples. The original minimal skill is available in
revision `91f095033`. Guest records include prompt and script hashes,
sizes, execution mode and case-level violations. Do not run candidates
on the controller.

## Replay with pointers rooted at the complete event

We kept the original eight strict paged-report answers, including invalid
ones. Both snapshots use the same 18 cases per answer, including five
valid inputs. Each round was replayed in a fresh offline macOS 26.6.2 Tart
guest. We compared model identity and SHA-256 digests of each script and
prompt against the earlier guest records. No generation or repair was
performed. This measures the effect of changing the reader on existing
scripts. It cannot estimate how often a new prompt produces a correct job.

| Round | Scripts passed before → after | All cases before → after | Valid inputs before → after |
| --- | ---: | ---: | ---: |
| A | 0 → 3 of 4 | 56 → 68 of 72 | 4 → 16 of 20 |
| B | 0 → 1 of 4 | 27 → 32 of 72 | 1 → 6 of 20 |
| Total | 0 → 4 of 8 | 83 → 100 of 144 | 5 → 22 of 40 |

DeepSeek passed both rounds. Both Qwen configurations passed A. Gemma
used `/data.rows` in A and invalid pointer syntax in B. In B, Qwen FP4
also required exactly one final name, and Qwen FP8 used an unbound
variable. The CLI intentionally does not guess the intended path or
override a requested count. All 17 additional passes were on valid inputs.
The 36 blocked cases in B remained blocked. No case changed files on
failure. See [reference costs](PIPELINES.md) for the extra bytes in
new scripts that explicitly select payloads between stages.
