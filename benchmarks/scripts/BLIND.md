# Paired blind delivery trial

Before sampling, freeze this protocol, the three tasks in `blind.py`, the
prompt builder, the skill, the delivery checks and the grader. Use the
same 20 hidden scenarios per task in each arm. Include a retry lifecycle
for each task. Send providers only the public prompt and, on static
rejection, their previous submission and static diagnostic. No provider
tools, test execution or runtime feedback. Never manually edit answers.

Schedule one independent Bash answer per task and arm for GPT-6 Luna,
Gemini Helium, DeepSeek V4.1 Flash 1214 FP4, Gemma 3 12B IT INT4, and
Qwen 3.5 9B FP4 and FP8 via OpenRouter. Use the previous provider pins
for the quantized routes. Within a route use identical settings, a
12,000-token ceiling per response and at most two revisions by the same
route. Shuffle the initial 36 jobs with seed 42. A transport failure
without an answer may be retried on the same route. No answer selection.
Strip one enclosing Markdown fence. Truncated, empty, multiple-block or
unsafe answers count as undelivered. Account separately for API failures.

Use the [delivery gate](DELIVERY.md) on both platforms. If either target
rejects a submission, return its diagnostics. A previously clean target
must be checked again for portability. Freeze before the first candidate
execution. Use offline Linux containers and disposable macOS Tart clones.
First check expected results with independent trusted controls. No
unreviewed programs on a persistent machine.

Primary outcome is complete scripts over all 18 scheduled slots per arm.
Separately report complete scripts per delivery, false successes, wrong
changes, first writes, scenario totals, and paired sizes. No credit for
a failed lifecycle. Compare identical frozen answers on both platforms,
never double the generation count. Keep failures even if obvious to fix.
