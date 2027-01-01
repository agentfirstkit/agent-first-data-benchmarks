# New script tasks · 2026-12-27

Three tasks were added after the CLI redesign at `96b83f2d3`.
The scenarios draw on [CI matrices](https://docs.github.com/en/actions/how-tos/write-workflows/choose-what-workflows-do/run-job-variations),
[build artifacts](https://docs.github.com/en/actions/tutorials/store-and-share-data)
and [reading TOML metadata](https://docs.python.org/3/library/tomllib.html).
All fixtures are synthetic. The YAML exercise uses a simplified local
mapping. No workflow runs and no archive is opened.

## Method

Claude Haiku 5.5 generated one script per task, platform and arm in separate
tool-disabled sessions. The plain arm received the task, the guide arm also
received general scripting advice, and the required arm received that advice
plus the CLI reference and a request to use afdata. All six required scripts
called afdata. Generation was grouped by task. Two Windows TOML generations
(plain and guide) timed out at 140 seconds and were retried with a 360 second
limit. Only completed scripts were graded. This measures completed responses
and cannot estimate generation failure rates.

We reviewed the scripts before executing them on temporary trees with the
native shell. Each arm ran 13 valid and 17 invalid cases. A full script pass
requires all ten cases for that task. Cases sharing a script are correlated.
The reviewed reference scripts independently passed all 30 new cases on
each platform. They are excluded from the model scores.

## Results

| Platform and arm | YAML | TOML | Artifacts | Cases | Full scripts |
| --- | ---: | ---: | ---: | ---: | ---: |
| macOS Bash, plain | 10 | 5 | 10 | 25/30 | 2/3 |
| macOS Bash, guide | 10 | 5 | 10 | 25/30 | 2/3 |
| macOS Bash, required | 10 | 10 | 10 | 30/30 | 3/3 |
| Windows PowerShell 5.1, plain | 10 | 10 | 10 | 30/30 | 3/3 |
| Windows PowerShell 5.1, guide | 10 | 5 | 10 | 25/30 | 2/3 |
| Windows PowerShell 5.1, required | 8 | 9 | 10 | 27/30 | 1/3 |

Every failure was a refusal on valid input with the fixture unchanged.
No arm showed damage or false success. There is no evidence here for a
reduction in destructive errors.

Both Bash controls imported `tomllib`, unavailable in the system Python
3.9.6. They refused all five valid metadata inputs. The required script
used `find` for exact filenames and afdata for TOML. This advantage depends
on the installed runtime.

The Windows guide script implemented TOML parsing and called File.Replace
with a null backup path. A replay of the singleton input confirmed a path
error at replacement. The required YAML script counted `retry` keys across
the entire document and rejected a valid second job before editing.

Two single-change diagnostic replays isolated the other Windows refusals.
Using ordinal comparison in the generated BOM check fixed the YAML fixture
with a leading comment and CRLF. Setting Console.OutputEncoding to UTF-8
fixed the nested TOML fixture with a Chinese name. The original scripts
and scores remain unchanged.

For these tasks the highest-value follow-up is to teach agents when one
guarded operation suffices and how to avoid decoding native output in
PowerShell. Exact basename selection would let the package inventory use
a single collection call. Literal suffix matching also selects
`otherpyproject.toml`. Test any revisions on fresh tasks and repetitions.
The comparison uses the current CLI against controls without the tool.
It does not isolate the difference between two CLI releases.

## Follow-up with exact basename selection

The shared directory scan now supports `--name`. The reference package
inventory uses one collection call. The skill explains guarded operations,
batch preflight and native output encoding. The same three tasks were reused
after inspecting the earlier failures, so this is development feedback.

One fresh response per task and shell was collected with Claude Haiku 5.5
(tool-disabled print mode) and Gemini Helium Medium (local agy print mode
with a request to return only script text and use no tools). Each row covers
three scripts. Source lines include comments and blank lines.

| Model | Shell | Arm | Cases | Full scripts | Lines |
| --- | --- | --- | ---: | ---: | ---: |
| Haiku | Bash | required | 26/30 | 2/3 | 274 |
| Haiku | PowerShell | required | 30/30 | 3/3 | 213 |
| Helium | Bash | guide | 30/30 | 3/3 | 1232 |
| Helium | Bash | required | 30/30 | 3/3 | 85 |
| Helium | PowerShell | guide | 30/30 | 3/3 | 1747 |
| Helium | PowerShell | required | 30/30 | 3/3 | 101 |

Helium passed both arms with much shorter scripts when using the CLI.
Haiku had four refusals on valid inputs. Its Bash staging script reset
PATH, hiding the supplied binary. Removing only that assignment brought
the script from 6/10 to 10/10 in a separate diagnostic replay. Keep the
inherited tool search path when a runtime supplies executables.

The earlier Haiku required arm passed 57/60 cases with four complete
scripts. This round passed 56/60 with five complete scripts. Neither
comparison establishes an overall reliability improvement. No new Haiku
control was sampled. CLI changes, instructions and sampling varied together.

## GPT-6 Luna and DeepSeek V4.1 Flash follow-up

Both models used the CLI and reference at `fb87f762e`. GPT-6 Luna ran
through Codex CLI with ChatGPT login in ephemeral read-only mode. DeepSeek
used OpenRouter model `deepseek/deepseek-v4.1-flash-1214`. Three initial
responses hit the 14,000-token limit without script text. The initial
batch was discarded and all twelve DeepSeek scripts were generated again
with reasoning disabled. No diagnostic replays are included in the scores.

| Model | Shell | Arm | Cases | Full scripts | Lines |
| --- | --- | --- | ---: | ---: | ---: |
| Luna | Bash | guide | 23/30 | 1/3 | 288 |
| Luna | Bash | required | 29/30 | 2/3 | 153 |
| Luna | PowerShell | guide | 21/30 | 1/3 | 320 |
| Luna | PowerShell | required | 29/30 | 2/3 | 232 |
| DeepSeek | Bash | guide | 26/30 | 2/3 | 871 |
| DeepSeek | Bash | required | 25/30 | 1/3 | 724 |
| DeepSeek | PowerShell | guide | 21/30 | 1/3 | 919 |
| DeepSeek | PowerShell | required | 29/30 | 2/3 | 360 |

Three of six Luna required scripts and four of six DeepSeek required scripts
contained calls to afdata. Scores include every requested script regardless
of adoption. The Bash Luna YAML script edited bytes itself and silently
removed spaces before a comment. The Windows DeepSeek package script
treated nonempty text from `afdata value` as proof of a string, accepted
a number, replaced the existing output and exited successfully. This is
scored once as damage. No control script in this round changed an invalid
fixture. Every other failure was a refusal.

The DeepSeek Bash staging answer contained an unmatched opening Markdown
fence. The saved program scored 6/10. Removing that one line in a separate
replay gave 10/10. This failure concerns delivery of runnable code.

These are single generations on known tasks with different model clients.
The measured difference includes the prompt, reference and tool access.
Higher case counts here do not demonstrate fewer wrong writes. Subsequent
skill guidance on inherited PATH and loss of scalar type came after scoring.
