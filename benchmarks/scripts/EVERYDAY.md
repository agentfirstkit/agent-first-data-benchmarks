# Everyday shell scripts

## What to use

For the two tasks here, direct guidance and ordinary shell control flow
gave the most complete passes. Treat command restrictions as an opt-in
review aid. Keep the last working script and measure a proposed revision
against the same inputs before replacing it.

The local maintenance examples draw on publication checks and file
synchronization. The public references are [npm package metadata edits](https://docs.npmjs.com/cli/v11/commands/npm-pkg/)
and [scheduled workflows](https://docs.github.com/en/actions/reference/workflows-and-actions/events-that-trigger-workflows#schedule).
The fixtures contain invented names and data. No registry, scheduler,
production file or network service participates in grading.

- `release_note` is a one-time package.json version change. Check a typed
  privacy flag, guard the existing version and preserve other bytes.
- `refresh` is a recurring status report. Ten cases include one lifecycle
  with initial creation over stale output, unchanged input, new results,
  a damaged input, a paused run and recovery with a non-ASCII name. A
  fresh process runs each step in the same directory. Every step must
  pass. A failure or pause must preserve the exact previous report.
  This tests repeat invocations, not long-running processes or concurrency.

## Results

| Arm | macOS Bash | Windows PowerShell 5.1 | Full scripts | Passed cases | Blocked cases | Source lines | Bytes |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| A Plain | 78/80 | 52/80 | 7/16 | 130/160 | 0 | 3019 | 93048 |
| B Earlier reference | 62/80 | 63/80 | 9/16 | 125/160 | 10 | 1880 | 60209 |
| C Updated guidance | 80/80 | 72/80 | 14/16 | 152/160 | 0 | 1185 | 32425 |
| D C plus preflight and one repair | 60/80 | 62/80 | 11/16 | 122/160 | 30 | 1123 | 30227 |
| E Declare restrictions first | 76/80 | 52/80 | 11/16 | 128/160 | 20 | 903 | 26896 |

Byte counts come from the archived scripts matched by SHA-256. Only the final candidate counts for a repair.

Each model contributed two tasks on two platforms per arm. Entries below
count cases out of 40.

| Model | A | B | C | D | E |
| --- | ---: | ---: | ---: | ---: | ---: |
| GPT-6 Luna | 31 | 36 | 40 | 26 | 26 |
| Claude Haiku 5.5 | 32 | 32 | 40 | 40 | 40 |
| Gemini Helium Medium | 36 | 40 | 40 | 40 | 40 |
| DeepSeek V4.1 Flash 1214 | 31 | 17 | 32 | 16 | 22 |

C passed 76/80 on each task, including seven of eight complete refresh
lifecycles. Both C failures came from DeepSeek on Windows. Replaying the
package script exposed an unquoted generic dictionary type passed to
New-Object in a custom parser. The report script failed when it passed a
null backup path to File.Replace. The reference scripts use a typed
assertion and guarded edit for the package, and collect for the report.

In D, five scripts triggered a repair. Three revisions still
failed the gate. The revisions for two scripts that had passed before
review were blocked. One other passing script began refusing valid inputs.
The static check found real problems but also rejected working solutions.
No arm recorded damage, false success, timeouts or changes on failure.
This sample cannot establish a reduction in wrong writes.

## Method and limitations

We used Codex, Claude and agy in noninteractive modes, and OpenRouter
for DeepSeek with reasoning disabled. We collected one response per
model, shell and task for A, B, C and E. D reused C plus five revisions.
A single enclosing Markdown code fence was removed when present. One B
answer contained several code blocks and prose and failed Bash syntax
checking. Blocked scripts get zero credit, including on invalid fixtures.
Lines include comments, blank lines and rejected submissions. Native
invocations are requested, not assumed from the score.

The same binary per platform graded all tool arms. A and B were generated
before C and E. B used the skill from commit `eee66421e`. C changed both
the skill examples and the wording of the request. Same-host PowerShell
syntax checks for repair prompts used pwsh on macOS. Final grades used
the Windows parser, which also checks the 5.1 null backup argument.
A repair could therefore see fewer findings than its final grader.
No repair saw a private fixture. Samples are small, generations were
grouped, and a script's cases are correlated. The scores compare the
tested workflows and do not establish general model rankings.

## Repeat the improvement loop

1. Record the failure and minimize it into synthetic valid and invalid
   cases. Keep the public task independent of implementation details.
2. Run `scripts/test.sh scripts` and verify the reference scripts on both
   shells. Pin one executable per platform. Keep the reference text and
   prompt with every candidate. Use `--skill FILE` on both prompt and grade
   to select a saved skill snapshot.
3. Generate and review ordinary scripts using the [trial procedure](README.md#one-trial).
   Use the same initial candidate for native and checked. For example,
   from the repository root with AFDATA_BIN set on the target host:

~~~sh
python3 benchmarks/scripts/run.py prompt refresh --arm native --shell bash
python3 benchmarks/scripts/run.py check first.sh --arm checked --shell bash
python3 benchmarks/scripts/run.py prompt refresh --arm checked --shell bash --rejected first.sh
python3 benchmarks/scripts/run.py grade refresh first.sh --arm checked --revision second.sh --model MODEL --repetition 1
~~~

4. Request a revision only after rejection. Otherwise omit the revision.
   Report all arms together using `run.py report trials.jsonl`. Inspect
   refusals, blocked candidates and changes to invalid fixtures first.
   Keep the original answer and any diagnostic replay separate.
5. Prefer an explicit contract or shorter example to a new blanket ban.
   Freeze the next test set before evaluating a change. Confirm on new
   tasks and independent repetitions before adopting a mandatory rule.
