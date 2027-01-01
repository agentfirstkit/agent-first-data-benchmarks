# Three paired script experiments

Each round compares two adjacent versions of the guidance on one task.
The final row of each round uses the guidance available at that point.
These are separate experiments. The last version has only been sampled
on the migration task.

| Round and task | macOS Bash 3.2 | Windows PowerShell 5.1 | Full scripts | Lines |
| --- | ---: | ---: | ---: | ---: |
| 1. Guarded package edit | 30 → 30 | 30 → 30 | 6 → 6 | 221 → 224 |
| 2. Recurring report | 32 → 36 | 32 → 36 | 4 → 6 | 272 → 244 |
| 3. Documentation migration, first draft | 30 → 30 | 27 → 24 | 5 → 4 | 301 → 290 |
| 3. Same baseline, revised guidance | 30 → 30 | 27 → 30 | 5 → 6 | 301 → 247 |

Counts are passing cases out of 30 per platform, or 36 for the recurring
report. Full scripts are out of six. Lines include blank lines and comments.
All observed failures were valid inputs refused without changing files.

1. The first change distinguished a condition on a sibling field from a
   guard on the edited value and added a PowerShell example. Both groups
   passed every case. No improvement was measurable.
2. The second change documented type checks before filtering, retained
   duplicates, sorting and atomic output. The two new negative cases test
   absent and string-valued predicate fields. Both Luna scripts previously
   rejected the empty, singleton, hidden-file and lifecycle cases. The
   revised samples passed all twelve, including the six-step lifecycle.
3. The new task combines a case-sensitive configuration prerequisite with a
   literal edit of a command option in a Markdown file. It checks a second
   invocation on the same tree. The first guidance change emphasized the
   equals form for leading dashes. Luna still refused valid Windows inputs
   and Helium regressed. Diagnostic replay showed a rejected JSON argument
   for Luna and an unset `$args` variable under strict mode for Helium.
   The revision explicitly distinguishes string
   arguments from JSON literals in Windows PowerShell. All six fresh
   samples passed. The same six baseline scripts were replayed and their
   hashes and per-case outcomes matched.

## Script size

Counts include the exact UTF-8 script bytes, comments, spaces and line
endings. Source hashes were matched to the saved trials. Prompts, model
explanations outside the script and fixtures do not count. Totals use the
revised third round once. Each task row covers three models per platform.

| Task | Bash lines | Bash bytes | PowerShell lines | PowerShell bytes | Combined bytes |
| --- | ---: | ---: | ---: | ---: | ---: |
| Package edit | 134 → 124 | 2347 → 1936 | 87 → 100 | 2589 → 2967 | 4936 → 4903 |
| Report | 170 → 124 | 4330 → 2670 | 102 → 120 | 3793 → 4640 | 8123 → 7310 |
| Migration draft | 121 → 135 | 2149 → 2670 | 180 → 155 | 5418 → 4641 | 7567 → 7311 |
| Migration revised | 121 → 126 | 2149 → 2896 | 180 → 121 | 5418 → 3594 | 7567 → 6490 |
| Selected total | 425 → 374 | 8826 → 7502 | 369 → 341 | 11800 → 11201 | 20626 → 18703 |

| Model | Cases out of 64 | Lines | Bytes |
| --- | ---: | ---: | ---: |
| GPT-6 Luna | 53 → 64 | 235 → 199 | 6074 → 4603 |
| Claude Haiku 5.5 | 64 → 64 | 334 → 308 | 9732 → 9068 |
| Gemini Helium Medium | 64 → 64 | 225 → 208 | 4820 → 5032 |
| Total | 181 → 192 | 794 → 715 | 20626 → 18703 |

Across these pairs, lines fell by 9.9% and bytes by 9.3%. Helium used fewer
lines but more bytes. The first migration draft used fewer bytes while
passing fewer cases. Check correctness before interpreting size.

## Interpretation and reproduction

The models were GPT-6 Luna, Claude Haiku 5.5 and Gemini Helium Medium.
For each task and snapshot, one response per model and platform used
the native arm with a pinned skill. The CLI executable was fixed within
each pair. The CLI help text also changed, but these prompts supplied the
skill excerpt, so this comparison cannot measure an effect of help text.
The two added predicate cases make older refresh scores incompatible.
An exploratory batch using different sorting terminology was excluded
before grading. Both measured prompts specify Unicode scalar order.

The 18 pairs in the three selected comparisons gained three full scripts,
all Luna. The Windows migration regression prompted the extra six samples.
Selection after inspecting failures and a single generation per cell limit
generalization. The scored tasks do not independently validate the last
revision on unfamiliar inputs. Use the [paired report](README.md#compare-two-versions-of-the-same-guidance)
with fresh samples for that purpose. Review scripts before running them.
