# Protocol composition under late failure

The benchmark uses reviewed scripts written for these tasks. It measures
whether a particular composition works and how many script bytes it takes.
It does not measure the probability of an agent choosing that composition.

## Complete-event pointers

With [pointers rooted at the event](../../docs/composition.md), the macOS
26.6.2 Tart reference run gave the following results. Each new stage
explicitly selects the values it needs. The control stayed at 939 bytes
and passed all 18 cases.

| Bash script | Passed cases | Previous bytes | Current bytes |
| --- | ---: | ---: | ---: |
| Paged report, one call | 18/18 | 166 | 171 |
| Paged report, five stages | 18/18 | 183 | 243 |
| Conditional dispatch | 12/12 | 369 | 450 |

The tables below record the earlier payload-relative CLI, including
Windows. Windows has not been rerun with complete-event pointers.

## Paged report

Read one invocation from a JSON Lines file. Expand pages, validate every
row, keep active names, deduplicate, sort and replace a previous report.
The same inputs run against the local shell control, a single afdata call
and five connected afdata processes. The Bash pipeline deliberately runs
without `pipefail` to exercise downstream rejection of an incomplete input.

| Platform | Implementation | Passed cases | Lines | UTF-8 bytes |
| --- | --- | ---: | ---: | ---: |
| macOS Bash 3.2 | System Python | 18/18 | 29 | 939 |
| macOS Bash 3.2 | Single stage | 18/18 | 1 | 166 |
| macOS Bash 3.2 | Five stages | 18/18 | 3 | 183 |
| Windows PowerShell 5.1 | Cmdlets and .NET | 18/18 | 25 | 1,077 |
| Windows PowerShell 5.1 | Single stage | 18/18 | 3 | 212 |
| Windows PowerShell 5.1 | Five stages | 18/18 | 6 | 308 |

Every implementation passed. The single stage was shortest. Five stages
preserved completion across four pipes. All arms preserved the prior report
when input failed, including after valid rows. The lifecycle case counts
once and runs three times in the same directory, with a truncated feed
between two successful runs. Each arm therefore ran 20 invocations per OS.

Cases include a valid empty sequence, no input, a missing or duplicate
terminal, an error after a page, a truncated terminal, a record after
completion, an unknown event, invalid UTF-8, a malformed page, an invalid
predicate and a bad selection on a discarded row.

## Conditional dispatch

Require a result-only readiness check before processing an array of groups.
Expand members and apply the first predicate. Only enabled members must
have valid names and a primary flag. Require exactly two distinct primary
names after filtering. This needs a boundary between the two validations.

| Platform | Passed cases | Lines | UTF-8 bytes |
| --- | ---: | ---: | ---: |
| macOS Bash 3.2 | 12/12 | 5 | 369 |
| Windows PowerShell 5.1 | 12/12 | 9 | 531 |

Only the pipeline implementation was measured on this task. A missing,
malformed or false gate blocked publication. Both early type errors and
late count mismatches left the previous route unchanged.

The first Windows run got the file trees and statuses right. The PowerShell
checker flagged adjacent stages as unchecked invocations. The revised
check recognizes direct protocol consumers in one pipeline and still flags
separate calls without an intervening status check. The final scripts
also consume the gate output privately to leave one terminal on stdout.

## Compared with the previous CLI

The same fixtures passed with the earlier three-stage pipeline (187 bytes
in Bash, 312 in PowerShell). Naming each operation separately saved four
bytes on this report but added two processes. The single call grew by 15
bytes on both platforms with explicit event input. Dispatch grew by 16
bytes from 353 and 515 respectively. No change in case pass rate was
observed. Process startup cost and agent error rates remain unmeasured.

The pipeline uses the default JSON output. Each line carries one event.
A terminal result distinguishes zero matches from interrupted output.
The separate CLI integration test
`json_lines_store_values_separately_from_protocol_events` checks raw
JSON Lines export and reimport, including embedded newlines and nulls.
Raw exports have no completion marker and are outside the table above.

## Reproduce

Use the [standard Tart workflow](README.md#standard-macos-workflow).
The `--references` run covers the device comparison, ticket holdout,
paged report and dispatch. Compare the final device arms separately
from the deliberately fallible initial group. Windows results require
a separate disposable Windows machine.

The control retains the system PATH without afdata. Treatment scripts
receive only afdata on PATH. PowerShell still has cmdlets and .NET.
The harness compares exit status and complete fixture trees. It checks JSON
types and array order on success, exact bytes on failure. Counts include
whitespace and comments in each script, excluding prompts and fixtures.

The controls implement the fixture requirements. The benchmark does not
measure partial disk writes, resource exhaustion, arbitrary process exits
after a valid result, concurrent changes, or all Unicode sorting cases.
The file sink is the final operation. An earlier independent write cannot
be rolled back by a later stage. See [composition](../../docs/composition.md).
