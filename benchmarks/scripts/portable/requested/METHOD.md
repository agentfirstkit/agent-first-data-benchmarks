# Does a direct instruction change adoption?

This is an exploratory follow-up. We planned it after reading the first
six pairs of submissions from the [primary study](../METHOD.md) and
before grading them. Only one of those six scripts with afdata available
mentioned the command. This observation motivates a different question.

Keep the primary experiment intact. After its 42 sessions, start one fresh
session per model and task, including the byte control. Use the same binaries,
agent, task prompts, environments, command inventory, help, limits, grading,
probes and [operating notes](../../pi/afdata-tools.md) as arm A. Append
[this instruction](../../pi/afdata-requested.md) to its system prompt.

> Use afdata in the delivered script for the data operations it supports. Keep Bash for control flow and Unix tools for other operations.

No tool is disabled and there is no enforcement in the grader. The only
planned change in what the agent receives is this generic instruction.
Keep all 12 [assigned slots](plan.csv), even without delivery.

Report correct adoption on the nine main slots and joint delivery on those
same slots. Show every model and task, including cases where the script
passes using other programs. Report the three byte controls separately.
Compare descriptively to the original optional arm, which has two
repetitions per model and main task. Time and sample sizes differ. There
is no concurrent control for this extension. Never add these results to
the 18 primary pairs or use them to replace the original scripts.
