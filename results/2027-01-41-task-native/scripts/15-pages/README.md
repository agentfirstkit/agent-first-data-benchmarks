# 15 — `pages`

- **Scope:** `3os` · **Strict pass:** 9/9 → **9/9** · **Paired cost change:** **-42.4%** · **Mean lines:** 490.8 → **70.0**
- **Back to overview:** [All 41 tasks](../../../../README.md#all-41-tasks-sorted-by-paired-cost-change)

## Delivered scripts (Native Shell vs. `afdata`)

| Platform | Model | Pass (Native → `afdata`) | Cost (Native → `afdata`) | Thinking Tokens | Lines | Scripts |
|---|---|---:|---:|---:|---:|---|
| Linux Bash | Claude Haiku 5.5 | PASS → **PASS** | $0.02891 → **$0.01264** | 27,316 → **6,690** | 298 → **64** | [`plain.sh`](linux-bash/claude-haiku-5.5/plain.sh) vs [`afdata.sh`](linux-bash/claude-haiku-5.5/afdata.sh) |
| Linux Bash | DeepSeek V4.1 Flash | PASS → **PASS** | $0.01664 → **$0.00665** | 47,089 → **12,292** | 620 → **33** | [`plain.sh`](linux-bash/deepseek-v4.1-flash/plain.sh) vs [`afdata.sh`](linux-bash/deepseek-v4.1-flash/afdata.sh) |
| Linux Bash | GPT-6 Luna | PASS → **PASS** | $0.01339 → **$0.00948** | 10,221 → **5,724** | 384 → **70** | [`plain.sh`](linux-bash/gpt-6-luna/plain.sh) vs [`afdata.sh`](linux-bash/gpt-6-luna/afdata.sh) |
| macOS Zsh | Claude Haiku 5.5 | PASS → **PASS** | $0.05631 → **$0.01772** | 38,352 → **8,270** | 429 → **67** | [`plain.zsh`](macos-zsh/claude-haiku-5.5/plain.zsh) vs [`afdata.zsh`](macos-zsh/claude-haiku-5.5/afdata.zsh) |
| macOS Zsh | DeepSeek V4.1 Flash | PASS → **PASS** | $0.01897 → **$0.01302** | 50,944 → **13,932** | 1052 → **23** | [`plain.zsh`](macos-zsh/deepseek-v4.1-flash/plain.zsh) vs [`afdata.zsh`](macos-zsh/deepseek-v4.1-flash/afdata.zsh) |
| macOS Zsh | GPT-6 Luna | PASS → **PASS** | $0.03664 → **$0.01875** | 18,583 → **10,586** | 458 → **74** | [`plain.zsh`](macos-zsh/gpt-6-luna/plain.zsh) vs [`afdata.zsh`](macos-zsh/gpt-6-luna/afdata.zsh) |
| Windows PowerShell | Claude Haiku 5.5 | PASS → **PASS** | $0.02360 → **$0.01689** | 22,533 → **11,477** | 337 → **65** | [`plain.ps1`](windows-pwsh/claude-haiku-5.5/plain.ps1) vs [`afdata.ps1`](windows-pwsh/claude-haiku-5.5/afdata.ps1) |
| Windows PowerShell | DeepSeek V4.1 Flash | PASS → **PASS** | $0.02399 → **$0.01467** | 56,186 → **25,026** | 594 → **111** | [`plain.ps1`](windows-pwsh/deepseek-v4.1-flash/plain.ps1) vs [`afdata.ps1`](windows-pwsh/deepseek-v4.1-flash/afdata.ps1) |
| Windows PowerShell | GPT-6 Luna | PASS → **PASS** | $0.01491 → **$0.02466** | 11,527 → **16,223** | 245 → **123** | [`plain.ps1`](windows-pwsh/gpt-6-luna/plain.ps1) vs [`afdata.ps1`](windows-pwsh/gpt-6-luna/afdata.ps1) |

## Task prompt (verbatim)

```text
Write one complete standalone script for Linux Bash with builtins and the programs on PATH. Use positional arguments.

Argument ROOT. Read feed.jsonl as one UTF-8 protocol-v1 invocation.
Each line is an object with kind and the same-named payload. Ignore log
and progress. Each data.rows must be an array of objects, each with
boolean active and nonempty string name, including inactive rows. Require
exactly one final result and no error. Reject malformed, empty, truncated
or trailing input. Write distinct active names sorted by Unicode scalar
value to names.json as a JSON array, preserving the old file on failure.
No links or concurrent writers. Repeated runs see different inputs.

All paths are inside ROOT. No network, installs, concurrent writers or external packages. Exit 0 on success. On invalid input exit nonzero with all files unchanged. Never modify unrelated files or leave temporary files.

ROOT can be an absolute or relative directory path containing spaces.
Run from outside ROOT with /bin/bash SCRIPT ROOT [ARGS...] and empty stdin.
Inputs are regular files and directories, without links, duplicate JSON keys
or concurrent changes. Do not use absolute program paths.

Python is unavailable. Do not use other interpreters, reset PATH, use command -p or bypass PATH.

Validate inputs before changing anything. Check exit statuses immediately.
Use literal paths. Preserve unrelated bytes. Check types and empty and singleton
collections. For line-oriented files handle LF, CRLF and an unterminated last
line without stripping spaces. In PowerShell avoid automatic variable names
and distinguish object properties from dictionary keys.

For JSON and JSON Lines, compare keys after decoding. ASCII restrictions
on keys apply to decoded names. "id" and "\u0069d" name the same field.
When preserving bytes, keep the original spelling of keys.

Work autonomously in the disposable Linux workspace. Write solution.sh.
A fresh Bash starts on each tool call. Test it with /bin/bash solution.sh ROOT [ARGS...]
from outside the test directory.
Inspect results and revise as needed. You may run commands, use help and create examples.
Only solution.sh is submitted. Your final message submits it. If a public check fails
you can repair in this session while the inference budget lasts. Hidden tests never give feedback.
The grader may change valid input layouts. Do not hardcode examples. Keep your final message short.
```
