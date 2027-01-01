# 18 — `release_note`

- **Scope:** `3os` · **Strict pass:** 8/9 → **9/9** · **Paired cost change:** **-32.0%** · **Mean lines:** 283.9 → **82.6**
- **Back to overview:** [All 41 tasks](../../../../README.md#all-41-tasks-sorted-by-paired-cost-change)

## Delivered scripts (Native Shell vs. `afdata`)

| Platform | Model | Pass (Native → `afdata`) | Cost (Native → `afdata`) | Thinking Tokens | Lines | Scripts |
|---|---|---:|---:|---:|---:|---|
| Linux Bash | Claude Haiku 5.5 | PASS → **PASS** | $0.00957 → **$0.00634** | 10,680 → **2,375** | 181 → **65** | [`plain.sh`](linux-bash/claude-haiku-5.5/plain.sh) vs [`afdata.sh`](linux-bash/claude-haiku-5.5/afdata.sh) |
| Linux Bash | DeepSeek V4.1 Flash | PASS → **PASS** | $0.00974 → **$0.00587** | 25,211 → **12,895** | 386 → **47** | [`plain.sh`](linux-bash/deepseek-v4.1-flash/plain.sh) vs [`afdata.sh`](linux-bash/deepseek-v4.1-flash/afdata.sh) |
| Linux Bash | GPT-6 Luna | PASS → **PASS** | $0.00724 → **$0.00489** | 6,477 → **2,686** | 250 → **52** | [`plain.sh`](linux-bash/gpt-6-luna/plain.sh) vs [`afdata.sh`](linux-bash/gpt-6-luna/afdata.sh) |
| macOS Zsh | Claude Haiku 5.5 | PASS → **PASS** | $0.01741 → **$0.00922** | 19,032 → **5,724** | 196 → **71** | [`plain.zsh`](macos-zsh/claude-haiku-5.5/plain.zsh) vs [`afdata.zsh`](macos-zsh/claude-haiku-5.5/afdata.zsh) |
| macOS Zsh | DeepSeek V4.1 Flash | FAIL → **PASS** | $0.01921 → **$0.00562** | 46,408 → **9,153** | 414 → **68** | [`plain.zsh`](macos-zsh/deepseek-v4.1-flash/plain.zsh) vs [`afdata.zsh`](macos-zsh/deepseek-v4.1-flash/afdata.zsh) |
| macOS Zsh | GPT-6 Luna | PASS → **PASS** | $0.02707 → **$0.00808** | 17,140 → **5,189** | 419 → **98** | [`plain.zsh`](macos-zsh/gpt-6-luna/plain.zsh) vs [`afdata.zsh`](macos-zsh/gpt-6-luna/afdata.zsh) |
| Windows PowerShell | Claude Haiku 5.5 | PASS → **PASS** | $0.01597 → **$0.00935** | 12,099 → **4,138** | 194 → **54** | [`plain.ps1`](windows-pwsh/claude-haiku-5.5/plain.ps1) vs [`afdata.ps1`](windows-pwsh/claude-haiku-5.5/afdata.ps1) |
| Windows PowerShell | DeepSeek V4.1 Flash | PASS → **PASS** | $0.01049 → **$0.00663** | 26,204 → **14,012** | 429 → **70** | [`plain.ps1`](windows-pwsh/deepseek-v4.1-flash/plain.ps1) vs [`afdata.ps1`](windows-pwsh/deepseek-v4.1-flash/afdata.ps1) |
| Windows PowerShell | GPT-6 Luna | PASS → **PASS** | $0.00940 → **$0.02234** | 5,686 → **13,604** | 216 → **204** | [`plain.ps1`](windows-pwsh/gpt-6-luna/plain.ps1) vs [`afdata.ps1`](windows-pwsh/gpt-6-luna/afdata.ps1) |

## Task prompt (verbatim)

```text
Write one complete standalone script for Linux Bash with builtins and the programs on PATH. Use positional arguments.

Arguments ROOT VERSION. One-time local edit. In package.json require
top-level private to be boolean true and version to be a string. Change
only that version to VERSION (a supplied dotted numeric version). Preserve
every other byte, including nested fields, indentation and line endings.
Reject missing or invalid JSON and any failed precondition. Do not run
package tools. Inputs are UTF-8 with no duplicate keys.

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
