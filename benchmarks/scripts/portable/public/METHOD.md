# External task pilot

These 12 fresh Pi sessions test whether the comparison transfers to two
published tasks. Freeze the [order](plan.csv) and [input hashes](inputs.json)
before sampling. We selected tasks after reading the problem statements,
for a structured report and a text aggregation requiring no online services.
The two tasks are purposive examples. They cannot estimate a suite score.

- The adoption report is [a public Skill2Env task](https://hub.harborframework.com/tasks/skill2env/task_eas-update-insights_myqi64cq)
  from revision 1. Use its unmodified workspace, EAS mock, fixtures, transcript,
  task statement and five verifier metrics. Report the arithmetic mean and
  whether all five are one. This task comes from the public corpus. The
  authors describe [S2EBench](https://arxiv.org/abs/2612.31936) separately.
- The [log summary](https://github.com/harbor-framework/terminal-bench-2-1/tree/12b7565679ce5006230b820666353673a133db93/tasks/log-summary-date-ranges)
  comes from Terminal-Bench 2.1. Run its deterministic log generator.
  Call both upstream Python tests on the saved CSV in a fresh guest. They
  must both pass. There is no network installation during verification.

Use the [primary study](../METHOD.md) models, Pi, budget and optional
guidance. Use a new offline Linux guest for each attempt. Both groups get
the 33 programs plus sha256sum and the EAS command where applicable.
The common footer limits the agent to Bash and these tools. Python runs
the upstream mock, generator, verifier and reference as needed. Agents
work directly on the requested deliverables. Each gets one session and no
verifier feedback. No skill is loaded and no tool is required beyond what
the upstream task asks for.

Run the reference and the empty workspace first. Require every metric to
be one and zero respectively. Score the saved output in a separate fresh
container using the original tests. Never expose the tests or solution in
the agent's container. Keep timeouts and missing deliveries. Count program
use separately from the verifier score.

This adapted comparison uses the local Linux image and Bash environment,
a common instruction footer and the Pi study budget. It omits the upstream
image builds, network setup, rubric judging and official leaderboard runs.
The reference for the log task skips the package installation line because
the required tools are present. The environment and model versions can
affect results. Do not redistribute prompts, fixtures, solutions or logs.
