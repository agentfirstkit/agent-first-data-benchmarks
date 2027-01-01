# 25 — `replace`

- **Scope:** `3os` · **Strict pass:** 9/9 → **9/9** · **Paired cost change:** **-20.0%** · **Mean lines:** 103.0 → **62.4**
- **Back to overview:** [All 41 tasks](../../../../README.md#all-41-tasks-sorted-by-paired-cost-change)

## Delivered scripts (Native Shell vs. `afdata`)

| Platform | Model | Pass (Native → `afdata`) | Cost (Native → `afdata`) | Thinking Tokens | Lines | Scripts |
|---|---|---:|---:|---:|---:|---|
| Linux Bash | Claude Haiku 5.5 | PASS → **PASS** | $0.00805 → **$0.00516** | 9,133 → **2,814** | 67 → **55** | [`plain.sh`](linux-bash/claude-haiku-5.5/plain.sh) vs [`afdata.sh`](linux-bash/claude-haiku-5.5/afdata.sh) |
| Linux Bash | DeepSeek V4.1 Flash | PASS → **PASS** | $0.00784 → **$0.00325** | 20,473 → **4,939** | 151 → **44** | [`plain.sh`](linux-bash/deepseek-v4.1-flash/plain.sh) vs [`afdata.sh`](linux-bash/deepseek-v4.1-flash/afdata.sh) |
| Linux Bash | GPT-6 Luna | PASS → **PASS** | $0.00380 → **$0.00284** | 4,149 → **2,178** | 85 → **21** | [`plain.sh`](linux-bash/gpt-6-luna/plain.sh) vs [`afdata.sh`](linux-bash/gpt-6-luna/afdata.sh) |
| macOS Zsh | Claude Haiku 5.5 | PASS → **PASS** | $0.00551 → **$0.01043** | 5,289 → **8,084** | 95 → **48** | [`plain.zsh`](macos-zsh/claude-haiku-5.5/plain.zsh) vs [`afdata.zsh`](macos-zsh/claude-haiku-5.5/afdata.zsh) |
| macOS Zsh | DeepSeek V4.1 Flash | PASS → **PASS** | $0.01210 → **$0.00479** | 22,131 → **6,456** | 100 → **41** | [`plain.zsh`](macos-zsh/deepseek-v4.1-flash/plain.zsh) vs [`afdata.zsh`](macos-zsh/deepseek-v4.1-flash/afdata.zsh) |
| macOS Zsh | GPT-6 Luna | PASS → **PASS** | $0.01625 → **$0.00804** | 12,957 → **6,872** | 122 → **76** | [`plain.zsh`](macos-zsh/gpt-6-luna/plain.zsh) vs [`afdata.zsh`](macos-zsh/gpt-6-luna/afdata.zsh) |
| Windows PowerShell | Claude Haiku 5.5 | PASS → **PASS** | $0.00859 → **$0.00752** | 5,931 → **5,374** | 84 → **75** | [`plain.ps1`](windows-pwsh/claude-haiku-5.5/plain.ps1) vs [`afdata.ps1`](windows-pwsh/claude-haiku-5.5/afdata.ps1) |
| Windows PowerShell | DeepSeek V4.1 Flash | PASS → **PASS** | $0.00595 → **$0.00508** | 13,756 → **10,320** | 123 → **85** | [`plain.ps1`](windows-pwsh/deepseek-v4.1-flash/plain.ps1) vs [`afdata.ps1`](windows-pwsh/deepseek-v4.1-flash/afdata.ps1) |
| Windows PowerShell | GPT-6 Luna | PASS → **PASS** | $0.00643 → **$0.01251** | 5,066 → **9,462** | 100 → **117** | [`plain.ps1`](windows-pwsh/gpt-6-luna/plain.ps1) vs [`afdata.ps1`](windows-pwsh/gpt-6-luna/afdata.ps1) |

## Task prompt (verbatim)

```text
Write one complete standalone script for Linux Bash with builtins and the programs on PATH. Use positional arguments.

Arguments ROOT OLD NEW. Replace exactly one occurrence of the nonempty
literal OLD with NEW in UTF-8 notes.txt. Reject invalid UTF-8, missing
files, no match or multiple matches. Preserve all other bytes.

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
