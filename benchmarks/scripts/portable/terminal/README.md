# Does the final result depend on afdata?

[中文报告](report-zh.md) · [Selection and assignment](METHOD.md) · [Session receipts](results.jsonl) · [Trace review](review.csv) · [Replay](REPRODUCE.md)

**One of six explicit requests led to a transformation used in the final output.**
Three other successful agents used afdata for inspection or checks. The six
optional sessions made no successful data calls. One opened help.

We picked two local data tasks from [Terminal-Bench 2.1](https://github.com/harbor-framework/terminal-bench-2-1/tree/12b7565679ce5006230b820666353673a133db93/tasks).
Pi ran GPT-6 Luna, DeepSeek V4.1 Flash 1214 and Gemma 4 31B IT once per
task and group in separate offline Linux guests. Each model had the same
Bash tools plus DuckDB for the merge or the public cost model for scheduling.
This is an adapted pilot with 18 sessions. It has no suite or leaderboard score.

In a [separate reminder experiment](reminders/README.md) the same note
appeared either on the first model request or on every request. Both groups
passed 5/6. Three passing deliveries in the repeated group depended on
afdata during replay. None did in the first-request group.

| Task and model | Ordinary tools | Optional afdata | Requested afdata | Role in the requested run |
| --- | --- | --- | --- | --- |
| Multi-source merge · Luna | Pass | Pass | Pass | Read and inspect |
| Multi-source merge · DeepSeek | Pass | Pass | Pass | Normalize JSON before SQL |
| Multi-source merge · Gemma | Pass | Pass | Fail | No call |
| Batch scheduling · Luna | Pass | Pass | Pass | Check fields |
| Batch scheduling · DeepSeek | Pass | Pass | Pass | Check fields |
| Batch scheduling · Gemma | Fail | Fail | Fail | Inspect lengths |
| **Passed** | **5/6** | **5/6** | **4/6** | **1/6 transformed data and passed** |

All three Gemma scheduling sessions invoked Python by absolute path despite
the instructions. They also missed the original performance requirements.
Counting each as a failure leaves both sets of totals unchanged. Gemma's
requested merge emitted a Parquet date instead of the required string.

## What changed on replay?

The agents were absent during these post-hoc checks. Each replay ran the
recorded actions again in a new guest. We confirmed byte-identical outputs
on the original inputs before changing one condition.

- **Remove afdata.** In the four successful requested runs, only DeepSeek's
  merge stopped producing a valid delivery. It projected source fields into
  a checked JSON array and read that file from DuckDB. The other three
  still produced identical files. Replay cannot measure how the agents
  would have adapted or what they learned from reading the data.
- **Reformat JSON Lines.** All six successful schedulers read the original
  text with awk. Reversing object keys and compacting separators preserved
  every value. Only two retained complete ID coverage in both plans.
  These inputs differ from the benchmark's pinned hashes.
- **Change one reader.** In the final DeepSeek requested scheduler, we took
  over the input step using `afdata raw values` with named paths. With the
  same scheduling code, both layouts produced the exact bytes of both
  accepted plans. This manual diagnostic gives no extra credit to the model.

The [controls and diagnostic receipts](diagnostics.json) include one
intentionally omitted conflict. All three upstream merge tests still passed.
The separate comparison across all mandatory fields and conflict values
detected the omission. All eight accepted merge outputs passed this extra check.
