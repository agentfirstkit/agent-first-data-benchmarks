# Can agents combine operations in Bash?

For the later multi-platform trial with the raw namespace and Bash kit, see [step results](STEPS.md).

These tasks require decisions across multiple inputs. A correct solution
can use any number of lines. The grader observes exit status and the file
tree, including unrelated files and leftover temporary files under ROOT.
It does not prove that the script avoided every unnecessary read or write.

| Task | Decision | Repeated invocation on the same tree |
| --- | --- | --- |
| Routing | An enabled policy permits fallback only on boolean false. Validate selected records before publishing sorted unique names. | Refresh, repeat, switch sources, encounter corrupt input and keep the last report |
| Quorum | A freeze bypasses voting. Validate all three votes, including late vetoes, before editing a string without reformatting. | Promote, repeat, receive veto |
| Rollout | Authorization controls two services. Skip upgraded services and validate every pending service before the first write. | Upgrade, repeat, encounter drift in the second file, recover |

The [current suite](ASSESSMENT.md) has 30 scenarios per task including
two lifecycles. The [intermediate scoring audit](COMPOSITION-AUDIT.md)
used 18. The original results below used ten per task, including a
lifecycle that stopped on its first wrong result. Each scenario had equal
weight and a script needed to pass all ten.
The 30 scenarios include 14 valid initial invocations and 16 invalid ones.
A correct implementation executes 38 invocations. A refusal can be correct
for invalid input only if the file tree stays unchanged. The tests cover
validation failures, not crashes, concurrent writers or disk exhaustion.

## Sampling and execution

Run the [Tart workflow](README.md) with `--references` to verify both
[reference implementations](composed_refs.py). Run `--prompts` and select
`routing`, `quorum`, `rollout` with `guide` (standard tools and Python 3)
or `minimal` (Bash builtins and afdata on PATH with the current Skill).
For the diagnostic arm use `minimal` and add
`--skill benchmarks/scripts/prompts/composition.md` to both prompt export
and grading. The [card](prompts/composition.md) replaces the Skill. The
strict executor excludes loops and branching, so it cannot run these jobs.
A reduced PATH is a dependency constraint, not enforcement of tool use.

We sent only prompts to OpenRouter. Each model got one fresh answer per
task and arm with a 12,000-token ceiling and no repair. Reasoning was
requested off except for Helium, which required reasoning and used low.
Provider defaults otherwise applied. A preliminary 4,800-token run produced
empty answers and was discarded in full. The diagnostic card was written
after observing CLI errors. It is informed by these tasks, not a holdout.

Remove a single enclosing Markdown fence only. Count refusals and truncated
responses as failed attempts without running them. Review the remainder
before `--reviewed` in disposable, offline macOS 26.6.2 Tart clones with
Bash 3.2 and Python 3.9.6. Bash syntax rejection counts as ten failed
scenarios. See [per-answer records](composition-scores.csv) for hashes,
status and byte counts. Bytes count the submitted source including comments,
excluding prompts. Empty score fields mean no submitted script to grade.

## First answers

| Model / OpenRouter route | Standard | Skill | Composition card |
| --- | ---: | ---: | ---: |
| GPT-6 Luna / OpenAI (luna) | 0/3 | 0/3 | 2/3 |
| Gemini Helium / Google (helium) | 3/3 | 2/3 | 3/3 |
| DeepSeek V4.1 Flash 1214 / ModelRun FP4 (flash) | 2/3 | 0/3 | 2/3 |
| Gemma 3 12B IT / NextBit INT4 (gemma) | 0/3 | 0/3 | 0/3 |
| Qwen 3.5 9B / Darkbloom FP4 (q4) | 0/3 | 0/3 | 0/3 |
| Qwen 3.5 9B / SiliconFlow FP8 (q8) | 0/3 | 0/3 | 0/3 |

Quantization labels are requested provider routes with fallback disabled.
Different models and providers cannot isolate precision effects. The afdata
executable SHA-256 was `2a3835c1bf70c68fc55f0936617bc7adafc1eeb049991f5c8612d686bae24c46`.

| Measure | Standard | Skill | Composition card |
| --- | ---: | ---: | ---: |
| Entire scripts | 5/18 | 2/18 | 7/18 |
| Routing / quorum / rollout scripts passed out of six each | 1 / 2 / 2 | 1 / 1 / 0 | 1 / 3 / 3 |
| Scenarios | 100/180 | 92/180 | 115/180 |
| Valid initial calls completed | 33/84 | 12/84 | 43/84 |
| Wrong result with exit zero | 1 | 0 | 5 |
| Nonzero exit with changes | 0 | 0 | 0 |
| Source bytes across 16 matched submissions | 92,194 | 67,557 | 41,870 |
| Lines across the same 16 | 3,078 | 2,071 | 1,555 |

Both original arms lost Qwen FP4 routing to refusal and rollout to
truncation. Count these as zero successes on all scheduled scenarios and
valid inputs. Exclude those two task/model pairs from all three size
columns. Keep complete submissions with syntax errors in size comparisons.
The reviewed reference implementations passed 30/30 scenarios on each
side, using 3,192 bytes for Python in Bash and 1,397 for Bash with afdata.

Correction: the [archived diagnostic card](prompts/archive/composition.md) incorrectly said there was no
`get` command. It exists and produces an event, with the value under
`/result/value`. The bare reader is now documented as `raw read`. The
original card is preserved for reproducibility. Count a wrong flag or a
wrong assumption about output separately from the choice of verb.

Nine original Skill answers contained the literal `afdata get`. None of the
card answers did. The card demonstrates reading a JSON value, distinguishing
false from error, and validating before writing. It cannot correct a wrong
path or decision. Luna used a health file inside each directory instead of
the specified sibling JSON file in both its standard and card answers.
Gemma's card quorum script guarded the update on an empty read result and
returned success without the required change. All five wrong successes in
that arm came from this one script. Four of the six Qwen card submissions
failed Bash syntax checks.

The two additional full passes over standard tools came from Luna alone.
These samples support testing a dedicated composition guide on unseen tasks.
They do not justify banning system utilities or promoting the card without
further evaluation. Keep separate counts for false success and valid work.
