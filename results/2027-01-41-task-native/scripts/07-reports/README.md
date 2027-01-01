# 07 — `reports`

- **Scope:** `3os` · **Strict pass:** 9/9 → **9/9** · **Paired cost change:** **-52.5%** · **Mean lines:** 354.9 → **76.7**
- **Back to overview:** [All 41 tasks](../../../../README.md#all-41-tasks-sorted-by-paired-cost-change)

## Delivered scripts (Native Shell vs. `afdata`)

| Platform | Model | Pass (Native → `afdata`) | Cost (Native → `afdata`) | Thinking Tokens | Lines | Scripts |
|---|---|---:|---:|---:|---:|---|
| Linux Bash | Claude Haiku 5.5 | PASS → **PASS** | $0.01872 → **$0.01224** | 20,016 → **7,504** | 263 → **63** | [`plain.sh`](linux-bash/claude-haiku-5.5/plain.sh) vs [`afdata.sh`](linux-bash/claude-haiku-5.5/afdata.sh) |
| Linux Bash | DeepSeek V4.1 Flash | PASS → **PASS** | $0.01184 → **$0.01375** | 31,268 → **29,305** | 477 → **55** | [`plain.sh`](linux-bash/deepseek-v4.1-flash/plain.sh) vs [`afdata.sh`](linux-bash/deepseek-v4.1-flash/afdata.sh) |
| Linux Bash | GPT-6 Luna | PASS → **PASS** | $0.01447 → **$0.00763** | 11,038 → **5,842** | 370 → **64** | [`plain.sh`](linux-bash/gpt-6-luna/plain.sh) vs [`afdata.sh`](linux-bash/gpt-6-luna/afdata.sh) |
| macOS Zsh | Claude Haiku 5.5 | PASS → **PASS** | $0.10689 → **$0.01088** | 45,887 → **7,500** | 359 → **59** | [`plain.zsh`](macos-zsh/claude-haiku-5.5/plain.zsh) vs [`afdata.zsh`](macos-zsh/claude-haiku-5.5/afdata.zsh) |
| macOS Zsh | DeepSeek V4.1 Flash | PASS → **PASS** | $0.01618 → **$0.01321** | 39,119 → **24,857** | 553 → **50** | [`plain.zsh`](macos-zsh/deepseek-v4.1-flash/plain.zsh) vs [`afdata.zsh`](macos-zsh/deepseek-v4.1-flash/afdata.zsh) |
| macOS Zsh | GPT-6 Luna | PASS → **PASS** | $0.01924 → **$0.00975** | 12,512 → **6,291** | 313 → **66** | [`plain.zsh`](macos-zsh/gpt-6-luna/plain.zsh) vs [`afdata.zsh`](macos-zsh/gpt-6-luna/afdata.zsh) |
| Windows PowerShell | Claude Haiku 5.5 | PASS → **PASS** | $0.01378 → **$0.01343** | 15,728 → **9,316** | 246 → **150** | [`plain.ps1`](windows-pwsh/claude-haiku-5.5/plain.ps1) vs [`afdata.ps1`](windows-pwsh/claude-haiku-5.5/afdata.ps1) |
| Windows PowerShell | DeepSeek V4.1 Flash | PASS → **PASS** | $0.01358 → **$0.01631** | 34,578 → **32,824** | 493 → **115** | [`plain.ps1`](windows-pwsh/deepseek-v4.1-flash/plain.ps1) vs [`afdata.ps1`](windows-pwsh/deepseek-v4.1-flash/afdata.ps1) |
| Windows PowerShell | GPT-6 Luna | PASS → **PASS** | $0.00974 → **$0.00934** | 7,735 → **5,273** | 120 → **68** | [`plain.ps1`](windows-pwsh/gpt-6-luna/plain.ps1) vs [`afdata.ps1`](windows-pwsh/gpt-6-luna/afdata.ps1) |

## Task prompt (verbatim)

```text
Write one complete standalone script for Linux Bash with builtins and the programs on PATH. Use positional arguments.

Argument ROOT. Read all regular files ending in .json directly in in/
(no recursion). Each must be an object with a nonempty string id and a
boolean ok. Write result.json as a UTF-8 JSON array of ids for which ok is
true, sorted ordinal ascending, keeping duplicates. Empty is valid. Reject
a missing input directory or any unreadable, malformed or invalid report.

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
Include matching dotfiles. Validate every report before publishing,
including those where ok is false. An array is not a report object.

Work autonomously in the disposable Linux workspace. Write solution.sh.
A fresh Bash starts on each tool call. Test it with /bin/bash solution.sh ROOT [ARGS...]
from outside the test directory.
Inspect results and revise as needed. You may run commands, use help and create examples.
Only solution.sh is submitted. Your final message submits it. If a public check fails
you can repair in this session while the inference budget lasts. Hidden tests never give feedback.
The grader may change valid input layouts. Do not hardcode examples. Keep your final message short.
```
