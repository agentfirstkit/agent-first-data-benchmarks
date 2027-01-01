# Did the same script work every time?

Each of routing, quorum and rollout has 30 scenarios. Across the 90
initial calls, 44 require changes, 11 require preserving the input and
35 require rejecting invalid input without changes. Six scenarios continue
on the same tree. A failed step stops that lifecycle. Record later steps
as unreached. A correct first write cannot compensate for a failed retry.

[Boundary fixtures](boundaries.py) cover empty and large sets, unusual
filenames, all vote combinations, late vetoes, typed flags, partial
upgrades and recovery after malformed input. The harness checks include
three deliberately incorrect programs that passed the previous cases.

## Replay of selected Bash scripts

[Per-run evidence](reliability-evidence.csv) records 132 trials grouped by
task and exact script bytes. We reused seven previously successful pairs
(Helium and Luna on all tasks and DeepSeek Flash on routing) plus two
known failures. No new model calls were sampled.

| Environment | Ordinary task passes | Passed all observed checks | Median bytes |
| --- | ---: | ---: | ---: |
| Standard tools and Python | 7/7 | 7/7 | 3,726 |
| Minimal PATH with afdata | 7/7 | 6/7 | 1,046 |

Each selected script ran twice on both Linux and macOS. Only minimal
scripts received two additional probes, each repeated twice per OS.
The two negative controls ran once per OS in ordinary mode and twice per
probe. Both failed. Gemma attempted a denied tool in 28 of 30 scenarios
per denial run. Qwen 9B FP8 failed quorum even without denial.

Flash produced correct files and statuses in all 30 ordinary routing
scenarios. Every audited scenario exposed an unknown command hidden by
redirection and a fallback. A separate Linux replay after the checker
change flagged line 27 before execution. The other six selected minimal
scripts had no preflight findings. The table measures this selected
sample, with extra diagnostics on one side. It cannot estimate model
success rates or justify removing tools.

## Reproduce the assessment

Use the [reviewed workflow](README.md) with unchanged script bytes and
different repetition numbers. Keep ordinary runs separate from each
probe. Set exactly one of these manifest options per minimal Bash probe.

- `"deny_tools": true` stops the job on a denied PATH command.
- `"audit_cli": true` buffers and relays each PATH-based afdata call's
  stderr, preserving its exit status. It counts `cli_unknown_command`,
  `cli_unknown_argument` and `cli_unregistered_combination` even if the
  caller discards stderr. The original outcome is in `task_verdict`.
  The wrapper changes timing and cannot observe calls bypassing PATH.

Combine raw JSONL trials from the same suite in an offline container.

```bash
bash benchmarks/scripts/linux.sh --assess linux.jsonl mac.jsonl probes.jsonl
```

The assessment rejects duplicate repetitions and incomplete scenario
lists. It compares outcomes within each platform, shell, binary and mode.
Disagreement yields `inconsistent`. Any observed failure otherwise yields
`failed`. A clean script needs two or more runs in every supplied
environment for `passed_repeatedly`. Missing environments are not inferred.
Check matrix coverage separately. Static findings in ordinary minimal
trials remain diagnostic. Use the checked arm to block before execution.

Snapshots include scratch space outside the task tree. Windows PowerShell
startup directories are initialized before comparing snapshots. Reads,
temporary changes reverted before exit, crashes between writes and
concurrent modification remain outside this evidence.
