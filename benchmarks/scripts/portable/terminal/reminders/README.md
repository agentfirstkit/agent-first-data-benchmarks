# Does repeating a short reminder change how agents read data?

[中文分析](../report-zh.md#每轮提醒能改变写法吗) · [Per-session review](review.csv) · [Receipts](results.jsonl) · [Run or verify](../REPRODUCE.md#compare-reminder-frequency)

**Both groups passed 5 of 6 tasks.** Three passing deliveries with a note
on every request stopped passing when we replayed the actions without
afdata. All five passes with a single note reproduced without it.

| Outcome across two tasks and three models | First request only | Every request |
| --- | ---: | ---: |
| Passed every upstream check | 5/6 | 5/6 |
| Successful afdata operation on actual data | 0/6 | 4/6 |
| Passed with afdata output feeding the delivery | 0/6 | 3/6 |
| Lost a pass when replayed without afdata | 0/5 | 3/5 |
| Total Pi tokens including cache reads | 1,740,496 | 1,892,322 |

In the merge task, Gemma collected DuckDB's JSON Lines into the array in
the conflict report. The other two models used DuckDB directly. All six
merges passed the upstream tests and the separate checks of required
fields, integer IDs and conflicts. In scheduling, Luna and DeepSeek
passed in both groups. With repeated reminders, both extracted named
fields with `afdata raw values` before grouping them in awk. Gemma
validated the records with `raw collect`, then used sed on the source text.

## What if the note also shows how to keep fields together?

We added three exploratory sessions on scheduling after seeing Gemma
return to sed. The original guide already showed `raw values` and
explained that each scalar occupies its own line. The extra note showed
how to make a row from those lines. All three models saw the same example
on every request, with generic fields and no scheduling advice.

> For single-line scalar fields without tabs, keep one row per record with one dash per field. For example
>
> ```bash
> set -o pipefail
> afdata raw values rows.jsonl --each '' /id /size | paste - -
> ```

| Scheduling only | First request only | Every request | Every request with example |
| --- | ---: | ---: | ---: |
| Used afdata fields in the final plans | 0/3 | 2/3 | 3/3 |
| Preserved both plans byte for byte after JSON reformatting | 1/3 | 2/3 | 3/3 |
| Passed the original task | 2/3 | 2/3 | 2/3 |

DeepSeek's repaired awk reader also survived reformatting in the first
group. In the example group, Gemma initially read a length as an ID.
It inspected the actual output and added `paste`. It retained every ID
on replay but still missed the scheduling performance requirement in
all three conditions. The example only handles fields known to be free
of tabs and line breaks. It does not escape arbitrary strings.

Each cell represents three runs. The example was chosen after observing
a failure. Repeated reminders changed which programs contributed in
these sessions. The data do not establish a general improvement in pass
rate, robustness or efficiency.

## What Pi received

Each session started in a new Linux guest with the original
[task and tools](../METHOD.md) of the optional group. We kept the
[task instructions and system guide](../../../pi/terminal_tasks.py),
budgets, binary, Pi 1.12.0 and OpenRouter route. We used GPT-6 Luna,
DeepSeek V4.1 Flash 1214 and Gemma 4 31B IT. Each model ran once per
task and condition. We alternated which condition started first across
pairs. The original 18 sessions remain separate.

Both conditions received the following [note](../../../pi/pilot.py) at
the end of the first outbound request.

> Prefer afdata for structured data when it fits. Feed the fields it extracts directly into the next step. Avoid re-parsing the original records as text. Keep Unix tools or SQL for the rest.

In `once` the note disappeared after that request. In `each` the same
note appeared once at the end of every request, after any tool replies.
The [hook](../../../pi/agent.mjs) adds a temporary system message. It
leaves the user prompt, tool output and saved history intact. Both
conditions always had the original guide. We counted 6 reminders in
109 model requests for `once` and 111 in 111 for `each`. The audit covers
outgoing Pi payloads. Provider-side formatting and model attention are
unobserved.

## How we checked use

We read the commands and file edits alongside invocation outcomes. Help,
failed calls and scratch examples alone received no use credit. A check
earned use credit but no transformation credit. A transformation required
the resulting fields or records to feed the delivered file.

We replayed the fixed actions in fresh guests. First we checked the output
bytes against the live run. Then we removed afdata. A previously accepted
delivery that failed this replay depended on the tool in the recorded
workflow. An agent free to adapt might have chosen another workflow.
For scheduling we also reversed JSON keys and removed separator whitespace
without changing any value. A layout pass requires each of the two plans
to contain exactly the expected 800 request IDs with their multiplicities.
We included complete plans that missed the cost model's performance check.
This additional diagnostic leaves the original scores unchanged.

The agents had no grader access. Their instructions excluded Python and
other language runtimes. The Bash path restriction is imperfect. DeepSeek
tried to edit with Perl in `each` and Gemma tried Python in `example`.
Both commands were unavailable. We reviewed the traces for actual execution.
The controller, public cost helper and graders still use Python.
