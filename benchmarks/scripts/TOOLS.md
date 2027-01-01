# Which utilities can a script omit?

Choose by operation. A reduced PATH can be useful for a dedicated script
runner. Keep the normal system tools available for unrelated jobs and OS
maintenance. Existing shell scripts still need their original commands.

| Typical tool | Operation covered by afdata | Keep the original tool for |
| --- | --- | --- |
| jq, yq | Read a pointer, check types, guard an edit, expand arrays, filter by equality and collect selected fields | General expressions, joins, arithmetic and format-specific query languages |
| grep | Test literal containment or a complete line, find literal text | Regular expressions, context lines and recursive content searches |
| sed | Replace literal text with an exact expected match count | Address ranges, regex captures and arbitrary line programs |
| find | Recursive file inventories by exact name or suffix, relative paths and NUL output | Metadata predicates, pruning and arbitrary actions |
| sort, uniq | Sort strings in Unicode scalar order and deduplicate strings, keeping first occurrences | Locale and numeric keys, adjacent run counts and external sorting |
| cp, mv, rm | Verified file copies, guarded rename and removal | Archive copies, preserving ownership and general directory tree management |
| timeout | Bound a child process and check its exit status | Signal policy and compatibility with existing timeout exit codes |

The operation list follows the [CLI reference](../../docs/cli.md). A matching
operation does not establish identical flags, exit codes or edge cases.
Structured input is required for collection operations. Arbitrary text lines
are not JSON strings. Finite stages default to 16 MiB of input per stage.

## Reviewed scripts on macOS Bash 3.2

| Tasks | System control | Mixed PATH | Only afdata on PATH |
| --- | ---: | ---: | ---: |
| Five device jobs | 54/54, 2,839 B | 54/54, 783 B | 54/54, 783 B |
| Ticket transition | 12/12, 356 B | 12/12, 160 B | 12/12, 160 B |
| Paged report | 18/18, 939 B | Unmeasured | 18/18, 166 B single call or 183 B pipeline |
| Conditional dispatch | Unmeasured | Unmeasured | 12/12, 369 B |

Reproduce with [device.py](DEVICE.md) including a second run with
`--holdout`, and [pipelines.py](PIPELINES.md). Mixed and reduced PATH
reuse the same device scripts. They test dependencies. Byte counts include
comments and whitespace. The controls include Python. No Linux image was
modified or tested. Shell builtins remain available. PATH is not a sandbox.

## Quantized model trials on disposable macOS

The unit is one reviewed model response. A script passes only when all
its cases pass. Each endpoint generated one Bash script per arm for each
of four tasks. Inventory has 12 cases, paged reporting 18, literal
replacement 10 and typed settings 10. Each arm therefore has 16 scripts,
200 cases, 96 valid inputs and 104 invalid inputs.

| Endpoint | Full scripts, ordinary → reduced | Cases, ordinary → reduced | UTF-8 bytes, ordinary → reduced |
| --- | ---: | ---: | ---: |
| DeepSeek V4.1 Flash 1214, ModelRun FP4 | 3 → 4 | 45 → 50 | 15,579 → 1,893 |
| Gemma 3 12B IT, NextBit INT4 | 0 → 1 | 24 → 32 | 5,856 → 3,627 |
| Qwen3.5 9B, Darkbloom FP4 | 0 → 0 | 26 → 27 | 19,244 → 17,485 |
| Qwen3.5 9B, SiliconFlow FP8 | 0 → 1 | 33 → 36 | 13,058 → 6,693 |
| Total | 3 → 6 | 128 → 145 | 53,737 → 29,698 |

The reduced arm passed inventory twice, paged reporting twice and the two
other tasks once each. Only DeepSeek completed all four. Valid inputs
succeeded 26/96 and 41/96 respectively. A script that refuses every job
can still get many invalid cases right. Source length fell from 2,004 to
963 lines including comments. Prompt lengths are excluded.

One ordinary inventory script failed Bash syntax checks and was blocked
on all 12 cases. Five reduced scripts had dependency or command findings.
The grader recorded these and measured behavior in the disposable guest.
One Qwen FP4 inventory script overwrote the report with an opening bracket
before calling an unavailable temporary-file utility. All ten valid cases
for that script failed after changing the fixture tree. This occurred zero
times in the ordinary arm. Neither arm changed a fixture on invalid input.

For a dedicated runner, check dependencies before granting write access.
Prefer a single validated publication such as `file list --output-file`
or a final `save`. Removing tools alone cannot prevent partial writes.
These data do not justify removing system utilities from a general host.

### Reproduction and limits

- Use the [Tart workflow](README.md#standard-macos-workflow) with Tart
  2.43.0, macOS 26.6.2 arm64, system Bash and Python 3.9.6.
  The base was `ghcr.io/cirruslabs/macos-tahoe-base` at digest
  `sha256:f747a1980f560701c3f91ea5559371df4d12d2ff78a4b0bf34ba2d48135bb51a`.
  The CLI artifact SHA-256 was
  `0282167d6d6cb41ca700b00c889b67b93d2900d56d732f04be76251fd298f3a1`.
- Compare `guide` with `minimal`. The latter changes both guidance and
  available executables. It retains Bash builtins. The prompts and tool
  access differ, so this does not isolate the effect of changing PATH.
- OpenRouter model IDs were `deepseek/deepseek-v4.1-flash-1214`,
  `google/gemma-3-12b-it` and `qwen/qwen3.5-9b`. Each request restricted
  the provider and quantization with no fallback, temperature 0.2,
  reasoning disabled and a 3,500 token limit. Provider routing labels
  describe hosted inference. They do not measure local hardware needs.
- The first fenced code block, or the entire response if unfenced,
  was scored without repair. Thirty original answers were reused.
  The two missing SiliconFlow ordinary answers for settings and paged
  reporting were sampled later with the same settings. All 32 were
  scored together in a new guest. No earlier host scores are included.
- Provider and precision vary together for Qwen. No causal claim about
  bit width or general success rate follows from one sample per cell.
