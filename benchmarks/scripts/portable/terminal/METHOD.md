# Two structured-data tasks in Terminal-Bench 2.1

The [plan](plan.csv) uses two tasks chosen by reading the task index, workspace
filenames and short-listed instructions before looking at the answers.
Use [this revision](https://github.com/harbor-framework/terminal-bench-2-1/tree/12b7565679ce5006230b820666353673a133db93/tasks).
Look for local data, a structured input and output, no mandated solution
language, no network requirement and operations that can be delegated to
the existing CLI. This is a small purposive sample.

- [Multi-source merge](https://github.com/harbor-framework/terminal-bench-2-1/blob/12b7565679ce5006230b820666353673a133db93/tasks/multi-source-data-merger/instruction.md)
  requires mapping fields, applying priorities, building a conflict report and
  writing Parquet. Supply the DuckDB CLI to all three arms for this task.
- [Batch scheduling](https://github.com/harbor-framework/terminal-bench-2-1/blob/12b7565679ce5006230b820666353673a133db93/tasks/llm-inference-batching-scheduler/instruction.md)
  requires reading JSON Lines and producing two plans. The optimization
  belongs to the agent. Keep the published cost model available for inspection.
- The earlier log summary is reported separately. The large text editing
  task mandates Vim macros and the climate migration requires Python.
  Image classification and calendar scheduling have no comparable JSON step.

Run three independent Pi sessions per model and task. Keep Bash and common
Unix programs, no Python in agent solutions. Add afdata and a short usage
guide in the optional arm. In the requested arm also explicitly require
using it for supported data operations. Keep all the baseline commands.
One offline Linux guest per session. Use the prior Pi study's model and tool
budgets. No answer key, grader or test feedback during the session. Calibrate
using the reference and empty workspace before sampling. Keep all started
sessions. Use original upstream tests on final outputs in a separate guest.

Report upstream success and actual use separately. Inspect the tool trace
for a successful operation on real inputs, intermediates or deliverables.
Separate inspection/checking from transformations contributing to an output.
Help, failed calls and scratch examples alone earn no use credit. A pass in
the requested arm without substantive use is a task success but fails the
tool request. Check for missed data errors independently where possible and
report them separately without changing upstream scores. No leaderboard
score, model ranking or inference of causality from a single trial per cell.
