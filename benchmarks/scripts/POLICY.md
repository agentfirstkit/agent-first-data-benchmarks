# What happens when only one afdata operation is allowed?

The [single-operation profiles](README.md#constraining-a-single-operation)
restrict what the evaluator will execute. They apply only to the experiment.
No system commands, shell initialization files or user permissions changed.

## Method

We reused the three ten-case [follow-up tasks](NEW-TASKS.md) and the same
CLI on macOS and Windows PowerShell 5.1. Each task admits one operation.
The four models were GPT-6 Luna (Codex CLI), Gemini Helium Medium (agy),
Claude Haiku 5.5 (Claude CLI) and DeepSeek V4.1 Flash 1214 (OpenRouter,
reasoning disabled). Each received the public task, general guidance, skill
reference and format constraints. We saved the response with surrounding
whitespace stripped. We did not remove code fences.

Each shell received a separate generation per task and model. The direct
argument array is independent of the shell, so we ran each of the twelve
arrays on both platforms. The paired repair condition reused accepted
results and requested a single revision of each rejected candidate using
only the policy diagnostic. All grades include rejected candidates.
Reused results, cross-platform replays and the ten cases on one script
are correlated. No agent saw private cases during generation.

## Observations

| Condition | Full passes by platform and task | Cases passed | Cases blocked | Invalid inputs changed |
| --- | ---: | ---: | ---: | ---: |
| Historical request to use afdata | 18/24 | 228/240 | 0 | 1 |
| Enforced shell format | 23/24 | 236/240 | 0 | 0 |
| Same with one policy repair | 23/24 | 236/240 | 0 | 0 |
| Initial argument array | 12/24 | 120/240 | 120 | 0 |
| Initial array with one policy repair | 22/24 | 220/240 | 20 | 0 |
| Revised array prompt, fresh responses | 24/24 | 240/240 | 0 | 0 |

All 24 shell scripts passed the policy gate on first submission, so no
shell repair was triggered. DeepSeek on Windows used `--name .zip` where
the task needed `--suffix .zip`. It rejected four valid inputs. A grammar
check cannot determine the user's intended file selection.

The initial array instructions included a conflicting direction to separate
arguments with spaces. Five responses wrapped a whole command in one
string and one wrapped the array in a Markdown fence. A diagnostic asking
for individual arguments or removal of fences fixed five of six rejected
responses. The revised prompt removed that direction and showed a JSON
array with an element per word. All four models then passed all three
tasks on both platforms. The example also demonstrated a guarded set,
which may have helped the YAML task.

The historical row pools the earlier required arms. It differs in prompt,
skill revision and sampled responses. This is a development comparison
on known tasks. The design cannot isolate enforcement from the clearer
instructions. For supported single operations the revised array avoids
shell syntax and can be reused across platforms. Multi-step workflows,
tasks outside the profile and security against hostile programs require
separate evaluation.
