# Paired study of portable Bash scripts

## Question and unit of analysis

Can agents deliver more correct portable scripts when an existing Bash
environment also offers afdata and a short introduction to its commands?
The [plan](plan.csv) fixes each slot before sampling. Each pair uses the
same model, task, repetition, user text and budgets. Order reverses between
the two repetitions of each main task. Three models each get two independent
pairs on each of three new tasks and one pair on a byte operation. That gives
18 main pairs and 3 control pairs, 42 sessions. Report the control separately.
OS runs, individual cases and repetitions of one prompt are dependent.

- U has Bash and the same [33 programs](../profiles.py) on each platform.
  Both arms get their program list in the Bash tool definition and these
  [Unix notes](../pi/unix-tools.md).
- A appends afdata to that list and adds [this card](../pi/afdata-tools.md)
  to the system prompt. Neither arm loads a skill, forces a command, blocks
  a standard utility or supplies a worked solution. The user never names
  afdata. The comparison includes onboarding. It does not isolate the effect
  of installing a binary or compare against Python, jq or a dedicated parser.
- Each session starts from scratch in Pi with new disconnected Linux and
  macOS guests. Each interaction reaches both. The agent can inspect help,
  invent examples, run scripts, see diagnostics and edit. Neither the
  reference programs nor hidden results are available to the agent.
  The controller uses Python. Generated scripts cannot.
- Use the [same Pi SDK and route](../pi/README.md), 8,192 tokens per reply,
  10 minutes, 40 model turns, 50 tool starts and 1,200,000 cumulative Pi
  tokens. Stop when a limit is observed. After truncation allow one neutral
  continuation in the same workspace with the original counters. A launch
  failure before contacting the model can be restarted with a fresh log.
  Keep every started slot, including errors, truncation and budget stops.

## Tasks and checks

The [task definitions](../portable.py) specify the user-facing text and
private cases. Both sets of [human references](../portable_refs.py) must
pass every case on both systems before any model call. Self-tests also run
four defective scripts, one per task, and require the expected defect to
be caught. All tasks use spaces in ROOT and exercise a relative ROOT.

| Task | Cases | What can go wrong |
| --- | ---: | --- |
| retry_budget | 18 | Wrong branch, quoted boolean, non-integral count, changed whitespace or unrelated field |
| replace_pair | 13 | Regex interpretation, overlapping matches, literal backslash, extra or missing final LF, wrong count |
| list_notes | 10 | Missing hidden name, recursive match, byte order, JSON escaping, lost previous report |
| preview_bytes | 7 | Short or binary input, off-by-one, existing output overwritten |

The JSON edit has an explicit flat, valid input grammar so both environments
have a realistic solution. The file list compares JSON values including order
and types. Every other file is compared byte for byte. Check the entire work
tree and adjacent scratch area on success and rejection. A wrong nonzero
status on valid input fails. An invalid input requires rejection without
changes. Selected successes have a second invocation in the same directory.
A first failure stops that case. Paths under the macOS system temporary
directory outside the workspace cannot be exhaustively checked.

## Scoring fixed before model calls

1. **Primary** is on-time delivery and every clean case on both systems for
   each of the 18 main pairs. Count both pass, only U, only A and neither.
   Report all slots by task and model. Do not drop a missing answer.
2. Report controls, false successes and failed steps that changed files.
   Count the last two on submitted scripts per OS. They can overlap.
   A budget snapshot can be diagnosed but never earns a delivery.
3. Independently replay A through a PATH probe. Confirm that auditing
   reproduces the clean scores. A correct use needs a complete success
   and a successful [target operation](../paired_evidence.py) on every
   necessary change. A third run refuses target calls before execution.
   Count only actual injections on required changes. Check nonzero status
   and unchanged files. These diagnostics cannot improve the clean score.
4. Compare script size only within pairs that both pass. Charge all sessions
   for time, tools and cumulative tokens, including failures and cache reads.
   Report counts rather than claims about all models. No ranking by an
   aggregate score mixing cost and correctness.

The agents have no external tools beyond the experimental shell and workspace.
PATH alone cannot isolate a process. Review source and tool traces
before guest execution. Treat candidate programs as untrusted text. Never
execute them on the controller.
