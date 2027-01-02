# Agent-First Data Benchmarks

Cross-platform, receipt-verified benchmarks for [Agent-First Data (`afdata`)](https://github.com/agentfirstkit/agent-first-data) — measuring strict pass rate, silent file corruption, LLM inference cost, output/thinking tokens, script size, and wall-clock time across **Linux Bash 5.2**, **macOS Zsh 5.9**, and **Windows PowerShell 5.1**.

> **Version tested:** a pre-release build of `afdata` v1.0.0 (results committed 2027-01-01, before the release). Three sessions were re-run on a later build with fixes. v1.0.0 and later releases have not been re-measured.

## Headline results: 41 tasks · 678 sessions · 3 real OS VMs · 3 models

| Metric | Native Shell | With `afdata` | Change |
|---|---:|---:|---:|
| Strict pass rate (339 paired comparisons) | 96.2% (326/339) | **97.9% (332/339)** | **+1.7 pp** (+6 passes) |
| Silent file corruptions | 1 | **0 / 339** | **Zero silent corruption** |
| Inference cost (321 common passes, 11,255 receipts) | $5.284 | **$3.251** | **−38.5%** (−40.0% on 35 3-OS tasks) |
| All-session total spend (all 678 sessions incl. failures) | $5.599 | **$3.457** | **−38.3%** |
| Cost per passing solution (incl. failures) | $0.01717 | **$0.01041** | **−39.4%** (up to **−60.4%**) |
| Total tokens incl. cache (321 common passes) | 177.7M | **108.4M** | **−39.0%** |
| Output / thinking tokens (321 common passes) | 9.56M / 6.50M | **4.90M / 2.98M** | **−48.7% / −54.1%** |
| Generated script lines (mean, 321 common passes) | 303.4 lines | **90.6 lines** | **−70.1%** (up to **−86.4%**) |
| End-to-end wall-clock time (321 common passes) | 20.2 hours | **12.2 hours** | **−39.4%** |

Dataset files: [`summary.csv`](results/2027-01-41-task-native/summary.csv) (all 678 sessions) · [`by-model-platform.csv`](results/2027-01-41-task-native/by-model-platform.csv) · [`by-task.csv`](results/2027-01-41-task-native/by-task.csv) · [`scripts/`](results/2027-01-41-task-native/scripts/) (all 678 delivered model scripts, numbered `01`–`41`) · [`exhibits/`](results/2027-01-41-task-native/exhibits/) · [`benchmarks/scripts/`](benchmarks/scripts/README.md)

## Cross-platform × model breakdown

| Model | Platform (Real VM) | Strict Pass (Native → `afdata`) | Corruptions | Paired Cost Change | Output / Thinking Tokens | Script Lines (Mean) | Wall-Clock Time |
|---|---|---:|---:|---:|---:|---:|---:|
| DeepSeek V4.1 Flash | Linux Bash 5.2 | 41/41 → 41/41 | 0 → 0 | **−48.9%** | −57.8% / −63.5% | 398 → 62 (−84.5%) | −48.6% |
| DeepSeek V4.1 Flash | macOS Zsh 5.9 | 36/37 → 37/37 | 0 → 0 | **−60.4%** | −66.6% / −71.0% | 494 → 67 (−86.4%) | −62.1% |
| DeepSeek V4.1 Flash | Windows PowerShell 5.1 | 35/35 → 35/35 | 0 → 0 | **−30.5%** | −36.6% / −43.3% | 477 → 105 (−77.9%) | −28.8% |
| **DeepSeek V4.1 Flash** | **All 3 OS (113 pairs)** | **112/113 → 113/113 (100%)** | **0 → 0** | **−47.6%** | **−54.5% / −60.2%** | **453 → 77 (−83.0%)** | **−47.6%** |
| Claude Haiku 5.5 | Linux Bash 5.2 | 39/41 → 38/41 | 0 → 0 | **−30.6%** | −43.4% / −53.4% | 185 → 82 (−55.9%) | −32.6% |
| Claude Haiku 5.5 | macOS Zsh 5.9 | 36/37 → 35/37 | 0 → 0 | **−48.0%** | −54.3% / −62.5% | 230 → 79 (−65.7%) | −53.1% |
| Claude Haiku 5.5 | Windows PowerShell 5.1 | 34/35 → 34/35 | 0 → 0 | **−18.7%** | −34.6% / −47.6% | 207 → 99 (−52.1%) | −6.5% |
| **Claude Haiku 5.5** | **All 3 OS (113 pairs)** | **109/113 → 107/113 (94.7%)** | **0 → 0** | **−35.5%** | **−45.6% / −55.7%** | **207 → 86 (−58.4%)** | **−35.0%** |
| GPT-6 Luna | Linux Bash 5.2 | 39/41 → 41/41 | 0 → 0 | **−43.5%** | −55.0% / −32.9% | 215 → 84 (−60.8%) | −32.1% |
| GPT-6 Luna | macOS Zsh 5.9 | 34/37 → 37/37 | 1 → 0 | **−54.8%** | −52.5% / −54.0% | 281 → 93 (−67.0%) | −44.6% |
| GPT-6 Luna | Windows PowerShell 5.1 | 32/35 → 34/35 | 0 → 0 | **+14.7%** | +2.2% / +10.1% | 223 → 158 (−29.2%) | +20.8% |
| **GPT-6 Luna** | **All 3 OS (113 pairs)** | **105/113 → 112/113 (99.1%)** | **1 → 0** | **−34.3%** | **−38.9% / −30.9%** | **239 → 109 (−54.2%)** | **−21.7%** |
| **Combined Total** | **All 3 OS (339 pairs)** | **326/339 → 332/339 (97.9%)** | **1 → 0** | **−38.5%** | **−48.7% / −54.1%** | **303 → 91 (−70.1%)** | **−39.4%** |

## All 41 tasks (sorted by paired cost change)

Every task — including negative controls (`preview_bytes`, `join_parts`) and 4 custom algorithmic Linux external tasks where native shell or a specialist language is cheaper — is reported below without cherry-picking.

| # | Task | Scope | Strict Pass (Native → `afdata`) | Cheaper Pairs | Paired Cost Change | Mean Script Lines |
|---:|---|---|---:|---:|---:|---:|
| 01 | [`01-packages`](results/2027-01-41-task-native/scripts/01-packages/) | 3-OS (Linux/macOS/Windows) | 9/9 → 9/9 | 9/9 | **-80.0%** | 617 → 71 |
| 02 | [`02-start_alerts`](results/2027-01-41-task-native/scripts/02-start_alerts/) | 3-OS (Linux/macOS/Windows) | 8/9 → 9/9 | 8/8 | **-75.3%** | 598 → 72 |
| 03 | [`03-ensure_alerts`](results/2027-01-41-task-native/scripts/03-ensure_alerts/) | 3-OS (Linux/macOS/Windows) | 8/9 → 9/9 | 8/8 | **-68.6%** | 633 → 97 |
| 04 | [`04-migrate`](results/2027-01-41-task-native/scripts/04-migrate/) | 3-OS (Linux/macOS/Windows) | 9/9 → 9/9 | 8/9 | **-66.4%** | 368 → 72 |
| 05 | [`05-stop_capture`](results/2027-01-41-task-native/scripts/05-stop_capture/) | 3-OS (Linux/macOS/Windows) | 9/9 → 9/9 | 8/9 | **-63.2%** | 363 → 75 |
| 06 | [`06-quorum`](results/2027-01-41-task-native/scripts/06-quorum/) | 3-OS (Linux/macOS/Windows) | 9/9 → 9/9 | 7/9 | **-52.7%** | 349 → 102 |
| 07 | [`07-reports`](results/2027-01-41-task-native/scripts/07-reports/) | 3-OS (Linux/macOS/Windows) | 9/9 → 9/9 | 7/9 | **-52.5%** | 355 → 77 |
| 08 | [`08-rollout`](results/2027-01-41-task-native/scripts/08-rollout/) | 3-OS (Linux/macOS/Windows) | 7/9 → 8/9 | 6/6 | **-51.9%** | 481 → 96 |
| 09 | [`09-ensure_limit`](results/2027-01-41-task-native/scripts/09-ensure_limit/) | 3-OS (Linux/macOS/Windows) | 9/9 → 9/9 | 8/9 | **-49.5%** | 354 → 96 |
| 10 | [`10-archive`](results/2027-01-41-task-native/scripts/10-archive/) | Unix-only (Linux/macOS) | 6/6 → 6/6 | 6/6 | **-46.8%** | 369 → 71 |
| 11 | [`11-promote`](results/2027-01-41-task-native/scripts/11-promote/) | 3-OS (Linux/macOS/Windows) | 9/9 → 9/9 | 9/9 | **-45.1%** | 414 → 66 |
| 12 | [`12-routing`](results/2027-01-41-task-native/scripts/12-routing/) | 3-OS (Linux/macOS/Windows) | 8/9 → 8/9 | 8/8 | **-44.5%** | 415 → 70 |
| 13 | [`13-csv_report`](results/2027-01-41-task-native/scripts/13-csv_report/) | 3-OS (Linux/macOS/Windows) | 9/9 → 9/9 | 8/9 | **-44.5%** | 246 → 74 |
| 14 | [`14-settings`](results/2027-01-41-task-native/scripts/14-settings/) | 3-OS (Linux/macOS/Windows) | 9/9 → 9/9 | 7/9 | **-42.7%** | 327 → 63 |
| 15 | [`15-pages`](results/2027-01-41-task-native/scripts/15-pages/) | 3-OS (Linux/macOS/Windows) | 9/9 → 9/9 | 8/9 | **-42.4%** | 491 → 70 |
| 16 | [`16-distribute`](results/2027-01-41-task-native/scripts/16-distribute/) | 3-OS (Linux/macOS/Windows) | 9/9 → 9/9 | 8/9 | -38.5% | 358 → 103 |
| 17 | [`17-select_zone`](results/2027-01-41-task-native/scripts/17-select_zone/) | 3-OS (Linux/macOS/Windows) | 9/9 → 9/9 | 7/9 | -35.4% | 363 → 74 |
| 18 | [`18-release_note`](results/2027-01-41-task-native/scripts/18-release_note/) | 3-OS (Linux/macOS/Windows) | 8/9 → 9/9 | 7/8 | -32.0% | 284 → 83 |
| 19 | [`19-handoff`](results/2027-01-41-task-native/scripts/19-handoff/) | 3-OS (Linux/macOS/Windows) | 9/9 → 9/9 | 8/9 | -30.3% | 312 → 90 |
| 20 | [`20-capacity`](results/2027-01-41-task-native/scripts/20-capacity/) | 3-OS (Linux/macOS/Windows) | 6/9 → 7/9 | 5/5 | -26.3% | 515 → 117 |
| 21 | [`21-catalog`](results/2027-01-41-task-native/scripts/21-catalog/) | Unix-only (Linux/macOS) | 6/6 → 6/6 | 5/6 | -26.3% | 105 → 46 |
| 22 | [`22-incident`](results/2027-01-41-task-native/scripts/22-incident/) | 3-OS (Linux/macOS/Windows) | 9/9 → 7/9 | 5/7 | -25.3% | 373 → 166 |
| 23 | [`23-update`](results/2027-01-41-task-native/scripts/23-update/) | 3-OS (Linux/macOS/Windows) | 9/9 → 9/9 | 7/9 | -22.7% | 328 → 116 |
| 24 | [`24-dispatch`](results/2027-01-41-task-native/scripts/24-dispatch/) | 3-OS (Linux/macOS/Windows) | 8/9 → 9/9 | 6/8 | -20.1% | 490 → 115 |
| 25 | [`25-replace`](results/2027-01-41-task-native/scripts/25-replace/) | 3-OS (Linux/macOS/Windows) | 9/9 → 9/9 | 7/9 | -20.0% | 103 → 62 |
| 26 | [`26-inventory`](results/2027-01-41-task-native/scripts/26-inventory/) | 3-OS (Linux/macOS/Windows) | 9/9 → 9/9 | 6/9 | -13.5% | 114 → 54 |
| 27 | [`27-matrix`](results/2027-01-41-task-native/scripts/27-matrix/) | 3-OS (Linux/macOS/Windows) | 7/9 → 9/9 | 5/7 | -8.8% | 359 → 240 |
| 28 | [`28-retry_budget`](results/2027-01-41-task-native/scripts/28-retry_budget/) | 3-OS (Linux/macOS/Windows) | 9/9 → 9/9 | 6/9 | -6.0% | 254 → 80 |
| 29 | [`29-refresh`](results/2027-01-41-task-native/scripts/29-refresh/) | 3-OS (Linux/macOS/Windows) | 9/9 → 9/9 | 5/9 | -5.0% | 390 → 103 |
| 30 | [`30-revise`](results/2027-01-41-task-native/scripts/30-revise/) | 3-OS (Linux/macOS/Windows) | 9/9 → 9/9 | 6/9 | +2.3% | 104 → 67 |
| 31 | [`31-copy`](results/2027-01-41-task-native/scripts/31-copy/) | 3-OS (Linux/macOS/Windows) | 9/9 → 9/9 | 5/9 | +8.2% | 125 → 112 |
| 32 | [`32-replace_pair`](results/2027-01-41-task-native/scripts/32-replace_pair/) | 3-OS (Linux/macOS/Windows) | 9/9 → 9/9 | 4/9 | +16.3% | 79 → 65 |
| 33 | [`33-list_notes`](results/2027-01-41-task-native/scripts/33-list_notes/) | 3-OS (Linux/macOS/Windows) | 9/9 → 9/9 | 6/9 | +18.5% | 101 → 58 |
| 34 | [`34-artifacts`](results/2027-01-41-task-native/scripts/34-artifacts/) | 3-OS (Linux/macOS/Windows) | 9/9 → 9/9 | 3/9 | +27.8% | 109 → 77 |
| 35 | [`35-tsv_edit`](results/2027-01-41-task-native/scripts/35-tsv_edit/) | 3-OS (Linux/macOS/Windows) | 9/9 → 9/9 | 2/9 | +36.1% | 264 → 152 |
| 36 | [`36-join_parts`](results/2027-01-41-task-native/scripts/36-join_parts/) | 3-OS (Linux/macOS/Windows) | 9/9 → 9/9 | 2/9 | +38.1% | 65 → 89 |
| 37 | [`37-multi-source-data-merger`](results/2027-01-41-task-native/scripts/37-multi-source-data-merger/) | **Terminal-Bench 2.1** (Linux, adapted) | 3/3 → 3/3 | 0/3 | +45.3% | 116 → 132 |
| 38 | [`38-llm-inference-batching-scheduler`](results/2027-01-41-task-native/scripts/38-llm-inference-batching-scheduler/) | **Terminal-Bench 2.1** (Linux, adapted) | 2/3 → 3/3 | 0/2 | +51.3% | 106 → 137 |
| 39 | [`39-preview_bytes`](results/2027-01-41-task-native/scripts/39-preview_bytes/) | 3-OS (Linux/macOS/Windows) | 9/9 → 9/9 | 1/9 | +55.3% | 69 → 86 |
| 40 | [`40-logs`](results/2027-01-41-task-native/scripts/40-logs/) | **Terminal-Bench 2.1** (Linux, adapted) | 3/3 → 3/3 | 0/3 | +72.3% | 52 → 67 |
| 41 | [`41-adoption`](results/2027-01-41-task-native/scripts/41-adoption/) | **Skill2Env** (Linux, adapted) | 3/3 → 2/3 | 0/2 | +237.1% | 336 → 319 |

## Featured side-by-side exhibits

See [`results/2027-01-41-task-native/exhibits/`](results/2027-01-41-task-native/exhibits/) for unmodified delivered scripts from the real VM runs:

- **`packages` (macOS Zsh, DeepSeek V4.1 Flash)**: [`packages-mac-zsh-plain.zsh`](results/2027-01-41-task-native/exhibits/packages-mac-zsh-plain.zsh) (1,021 lines — pipes `od -An -v -tu1` into a hand-rolled AWK TOML 1.0 parser; 79,422 thinking tokens; 13.9 min; $0.03463) vs. [`packages-mac-zsh-afdata.zsh`](results/2027-01-41-task-native/exhibits/packages-mac-zsh-afdata.zsh) (41 lines using `afdata query`; 8,051 thinking tokens; 2.4 min; $0.00443 — **7.8× cheaper**).
- **`start_alerts` (Linux Bash, DeepSeek V4.1 Flash)**: [`start-alerts-linux-bash-afdata.sh`](results/2027-01-41-task-native/exhibits/start-alerts-linux-bash-afdata.sh) (41 lines; $0.00228) vs. 799-line plain Bash ($0.01997 — **8.8× cheaper**).

## Methodology, receipts, and bug-fix disclosures

1. **Real OS guests**: Every session ran `Pi 1.12.0` directly inside isolated virtual machines — Apple container (**Linux Bash 5.2**, 41 tasks), Tart VM (**macOS Zsh 5.9**, 37 tasks), and UTM VM (**Windows PowerShell 5.1**, 35 tasks). `catalog` and `archive` rely on Unix-only filesystem semantics (filenames with newlines / POSIX permissions) and ran on Linux and macOS only. Four external benchmark tasks ran on Linux only using their upstream grading setups — 3 adapted from [**Terminal-Bench 2.1**](https://github.com/harbor-framework/terminal-bench-2-1) (`37-multi-source-data-merger`, `38-llm-inference-batching-scheduler`, `40-logs`) and 1 adapted from the public [**Skill2Env**](https://hub.harborframework.com/orgs/skill2env/datasets/skill2env) corpus (`41-adoption` / `task_eas-update-insights_myqi64cq@1`), each delivered as a single replayable script (these adapted tasks are not official full-suite leaderboard submissions).
2. **Offline hidden grading**: Each delivered script was graded offline in a fresh VM against unseen inputs including reordered JSON keys, Unicode key escapes, quoted multiline CSV/TSV cells, leading-dash values, special filenames, and invalid inputs that must leave files byte-for-byte intact.
3. **Billing reconciliation**: All **11,255 API responses** were reconciled against provider receipts ($2.2884 actual OpenRouter charges for DeepSeek V4.1 Flash; $6.7675 BYOK upstream estimates for Claude Haiku 5.5 and GPT-6 Luna; $9.0560 combined across both arms).
4. **Transparent bug-fix reruns**: During the initial 678-session sweep, 3 `afdata`-arm sessions hit real CLI/skill defects (`dispatch` Linux Claude Haiku, `rollout` Windows Claude Haiku and GPT-6 Luna). We fixed those defects in `afdata` (rejecting ambiguous `--nonempty` after `--require` and clarifying `--to text` capture) and re-ran those 3 sessions cleanly; all 3 passed with 0 damage. These 3 rows are explicitly tagged in `summary.csv` (`overlaid_fix` column).
5. **Earlier reliability & help studies**: Historical studies (including the 25-task 6-model stress suite where silent wrong writes dropped from 24.0% to 3.1%, the 41-task Luna portable Bash suite, and earlier pilots) and the full reproduction harness live under [`benchmarks/scripts/`](benchmarks/scripts/README.md).

## Running harness self-tests

```bash
python3 benchmarks/scripts/run.py self-test
python3 -I -B -X utf8 benchmarks/scripts/pi/test_discovery.py
bash benchmarks/scripts/run.sh test
```

## License

MIT
