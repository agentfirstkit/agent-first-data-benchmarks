# Complex Bash tasks after introducing raw output and shell steps

2026-12-28. CLI revision `1b71719a0`. The [tasks and lifecycle rules](COMPOSITION.md)
are unchanged. Each model saw the public prompt once per task and profile.
No repair, grading feedback or hidden fixtures. The three profiles were:

- Standard Bash utilities and Python 3 with general reliability guidance.
- Bash builtins and afdata on PATH with the [main Skill](../../skills/agent-first-data/SKILL.md).
- The same restricted PATH with a [short step reference](prompts/steps.md)
  replacing the Skill. It includes loading, conditions, validation and
  publication. The change combines several instructions, so this experiment
  cannot isolate the effect of a single helper.

OpenRouter routes were GPT-6 Luna (OpenAI), Gemini Helium (Google),
DeepSeek V4.1 Flash 1214 (ModelRun FP4) and Qwen 3.5 9B (SiliconFlow FP8).
Quantized routes requested those precisions with fallback disabled.
Reasoning was requested off except for low on Helium. The output limit
was 12,000 tokens. We stripped a single enclosing Markdown fence.
Qwen's main Skill routing response reached the limit mid-condition and was
scored as zero on all ten scenarios without execution. Other unusable answers
remain in the denominator, including a Python program submitted as Bash
and an unconditional success. The grader checks files and process status.
It does not certify the script's terminal event or prove exclusive tool use.

We replayed identical script bytes in an offline disposable macOS Tart clone
and an offline Linux container. These are paired observations of the same
answers. Never pool them as independent generations. The persistent Windows
VM ran only trusted PowerShell references. Routing, quorum and rollout each
passed 10/10 there. This gives no Windows model score.

## Results

Scripts passing every scenario, out of three per model. Each cell shows
macOS / Linux. See [per-script scores and digests](steps-scores.csv).
The CSV calls the profiles guide, minimal and steps respectively. A truncated
response has zero submitted bytes. Its digest identifies the incomplete text.

| Model | Standard | Main Skill | Step reference |
| --- | ---: | ---: | ---: |
| Luna | 2 / 2 | 0 / 0 | 2 / 2 |
| Helium | 3 / 3 | 3 / 3 | 3 / 3 |
| DeepSeek Flash FP4 | 2 / 2 | 0 / 0 | 0 / 1 |
| Qwen 9B FP8 | 0 / 0 | 0 / 0 | 0 / 0 |
| Total out of 12 | 7 / 7 | 3 / 3 | 5 / 6 |

| Measure per platform | Standard | Main Skill | Step reference |
| --- | ---: | ---: | ---: |
| Scenarios passed out of 120 | 89 / 89 | 65 / 65 | 92 / 94 |
| Valid first invocations passed out of 56 | 36 / 36 | 27 / 27 | 29 / 30 |
| Wrong outcome with zero exit | 0 / 0 | 17 / 17 | 0 / 0 |
| Failed with changes | 0 / 0 | 10 / 10 | 0 / 0 |
| Matched source bytes across 11 submissions | 55,790 | 26,132 | 18,092 |
| Matched source lines | 1,941 | 1,128 | 745 |

The step reference avoided many false successes, but ordinary tools still
completed more valid work. A script that rejects everything can earn 16/30
on invalid inputs alone. Qwen's step submissions passed no valid first call.
The size comparison excludes Qwen routing in all profiles, includes comments
and unsuccessful submissions, and excludes the installed kit.

Every complete step success was also a standard-tools success for that
model and task. Among the five paired successes on macOS, standard scripts
totaled 17,008 bytes and step scripts 4,332 bytes. Among the six on Linux
the totals were 24,782 and 6,088. These are selected successes.

Luna and DeepSeek each left one new path on five failed routing scenarios
under the main Skill. Cleanup invoked unavailable utilities. Four of those
ten failures involved invalid input. No existing path was modified or removed
on failure. Qwen contributed 16 of the 17 wrong successes.

## Platform check

DeepSeek's step rollout passed 8/10 on macOS and 10/10 on Linux.
It enabled `set -u` and expanded an empty pending array on an already
upgraded tree. A diagnostic replay changed only the loop expansion from
`"${pending[@]}"` to `${pending[@]+"${pending[@]}"}`. That version
passed 10/10 on both systems. It is excluded from the model scores.

The [controllers](README.md) accept the same reviewed manifest. Export
the step prompts with `--skill benchmarks/scripts/prompts/steps.md` and
use arm `minimal`. Copy the card beside the reviewed scripts and set
`"skill": "steps.md"` on those rows only. Use a fresh directory per batch.
All 33 scripts from the first batch reproduced their verdicts on both
systems after adding path counts to the grader. The remaining two complete
answers and the diagnostic replay were included in the final run only.
