"""Reviewed calibration scripts. No source or private case enters the Pi workspace."""

import checks
import pipelines
import robust
import robust_review
from robust_results import check_cases, load, require, slim_record
import windows_bench
import windows_composed


PS_KIT = r"""param([string]$Root)
$ErrorActionPreference = 'Stop'
$kit = afdata shell powershell
if ($LASTEXITCODE) { exit 1 }
. ([ScriptBlock]::Create(($kit -join [Environment]::NewLine)))
"""

POWERSHELL = {
    **windows_bench.REFERENCES,
    **{name: getattr(checks, name.upper())["powershell"] for name in (
        "settings", "migrate", "release_note", "update", "refresh", "packages", "matrix", "artifacts", "inventory")},
    "pages": pipelines.DIRECT["powershell"],
    "dispatch": r"""param([string]$Root)
$OutputEncoding = [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
afdata assert equals "$Root/gate.jsonl" /ready --equals-json true --result
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
afdata query "$Root/groups.json" --items /members --require /enabled --type boolean --where /enabled --equals-json true --require /primary --type boolean --require /name --type nonempty-string --where /primary --equals-json true --select /name --nonempty --unique --sort --require-count 2 --replace --output-file "$Root/route.json"
exit $LASTEXITCODE
""",
    **{name: PS_KIT + windows_composed.SCRIPTS[name] + "\nexit 0\n" for name in ("quorum", "rollout")},
    "ensure_limit": 'afdata set "$($args[0])/engine.json" /limits/workers --require-type integer --json 12\nexit $LASTEXITCODE',
    "start_alerts": 'afdata set "$($args[0])/monitor.toml" /delivery/alerts/enabled --expect /delivery/alerts/enabled --equals-json false --json true\nexit $LASTEXITCODE',
    "ensure_alerts": 'afdata set "$($args[0])/monitor.toml" /delivery/alerts/enabled --require-type boolean --json true\nexit $LASTEXITCODE',
    "catalog": 'afdata file list "$($args[0])/drawings" --recursive --suffix .svg --relative --replace --output-file "$($args[0])/catalog.json"\nexit $LASTEXITCODE',
    "copy": r"""param([string]$Root)
afdata file stage --from-lines "$Root/list.txt" --root "$Root/src" --leaf-only --skip-empty --destination "$Root/out"
exit $LASTEXITCODE
""",
    "select_zone": r"""param([string]$Root)
$p = afdata read --raw "$Root/context.json" /profile --require-type string
if ($LASTEXITCODE) { exit 1 }
if ($p -ceq '"hold"') { exit 0 }
if ($p -ceq '"home"') { $zone = 'local' } elseif ($p -ceq '"away"') { $zone = 'edge' } else { exit 1 }
afdata set "$Root/client.json" /network/zone --require-type string --text $zone
exit $LASTEXITCODE
""",
    "retry_budget": PS_KIT + r"""
if (!(Test-Afdata equals "$Root/worker.json" /active --equals-json true)) { exit 0 }
afdata set "$Root/worker.json" /attempts --require-type integer --json 6
exit $LASTEXITCODE
""",
    "revise": r"""$Root, $Old, $New = $args
afdata text replace "$Root/message.txt" "--old=$Old" "--new=$New" --count 1
exit $LASTEXITCODE
""",
    "preview_bytes": r"""param([string]$Root)
$ErrorActionPreference = 'Stop'
afdata file list $Root --name input.bin --require-count 1 | Out-Null
if ($LASTEXITCODE) { exit 1 }
$bytes = [IO.File]::ReadAllBytes("$Root/input.bin")
$out = [IO.File]::Open("$Root/preview.bin", [IO.FileMode]::CreateNew)
try { $out.Write($bytes, 0, [Math]::Min(17, $bytes.Length)) } finally { $out.Dispose() }
""",
    "distribute": PS_KIT + r"""
if (!(Test-Afdata equals "$Root/release.json" /publish --equals-json true)) { exit 0 }
Invoke-AfdataStep assert equals "$Root/approval.json" /signed --equals-json true
'["cover art.bin","index.txt"]' | afdata file stage --files - --root "$Root/bundle" --leaf-only --destination "$Root/shelf" --require-count 2
exit $LASTEXITCODE
""",
    "archive": PS_KIT + r"""
$p = "$Root/policy.json"
if (Test-Afdata equals $p /paused --equals-json true) { exit 0 }
$scope = afdata read --raw $p /scope --require-type string
if ($LASTEXITCODE) { exit 1 }
if ($scope -ceq '"team"') { $dir = "$Root/team" }
elseif ($scope -ceq '"public"') {
    Invoke-AfdataStep assert equals "$Root/consent.json" /granted --equals-json true
    $dir = "$Root/public"
} else { exit 1 }
$opts = @()
if (Test-Afdata equals $p /recursive --equals-json true) { $opts += '--recursive' }
afdata file list $dir --suffix .md --relative --replace --output-file "$Root/index.json" @opts
exit $LASTEXITCODE
""",
    "incident": PS_KIT + r"""
$t = "$Root/ticket.json"
$phase = afdata read --raw $t /phase --require-type string
if ($LASTEXITCODE) { exit 1 }
if ($phase -ceq '"closed"') { exit 0 }
if ($phase -cnotin '"open"', '"paged"') { exit 1 }
$critical = Test-Afdata equals "$Root/signals.json" /critical --equals-json true
$target = 'open'
if (!(Test-Afdata equals "$Root/signals.json" /muted --equals-json true)) {
    if ($critical) { $target = 'paged' } else {
        $east = Test-Afdata equals "$Root/east.json" /down --equals-json true
        if ((Test-Afdata equals "$Root/west.json" /down --equals-json true) -and $east) { $target = 'paged' }
    }
}
if ($phase.Trim('"') -ceq $target) { exit 0 }
if ($target -ceq 'open') { Invoke-AfdataStep assert equals $t /acknowledged --equals-json true }
afdata set $t /phase --expect /phase --equals-text ($phase.Trim('"')) --text $target
exit $LASTEXITCODE
""",
    "promote": checks.PROMOTE["powershell"],
    "routing": PS_KIT + r"""
if (!(Test-Afdata equals "$root/policy.json" /enabled --equals-json true)) { exit 0 }
if (Test-Afdata equals "$root/primary.json" /healthy --equals-json true) {
    $source = 'primary'
} else {
    Invoke-AfdataStep assert equals "$root/backup.json" /healthy --equals-json true
    $source = 'backup'
}
Invoke-AfdataStep query --directory "$root/$source" --suffix .json --require /live --type boolean --require /name --type nonempty-string --where /live --equals-json true --select /name --nonempty --sort --unique --replace --output-file "$root/routes.json"
exit 0
""",
    # Named PowerShell parameters can consume a positional value starting with a dash.
    "tsv_edit": r"""$Root, $Key = $args
$ptr = afdata path --raw '--' $Key state
if ($LASTEXITCODE) { exit 1 }
afdata set "$Root/jobs.tsv" $ptr '--id-at=' --id-field id --require-type string --text done
exit $LASTEXITCODE
""",
    "replace_pair": r"""$Root, $Old, $New = $args
afdata text replace "$Root/notice.txt" "--old=$Old" "--new=$New" --count 2
exit $LASTEXITCODE
""",
    "stop_capture": r"""param([string]$Root)
afdata set "$Root/recording.yaml" /audio/capture --expect /audio/capture --equals-json true --json false
exit $LASTEXITCODE
""",
    "list_notes": r"""param([string]$Root)
afdata file list "$Root/notes" --relative --suffix .md --replace --output-file "$Root/index.json"
exit $LASTEXITCODE
""",
    "capacity": r"""param([string]$Root)
$ErrorActionPreference = 'Stop'
$file = "$Root/queue.json"
$state = afdata read --raw $file /state --require-type string
if ($LASTEXITCODE) { exit 1 }
if ($state -ceq '"closed"') { exit 0 }
if ($state -cnotin '"open"', '"full"') { exit 1 }
$counts = foreach ($key in 'left', 'right', 'limit') {
    $n = afdata read --raw "$Root/loads.json" "/$key" --require-type integer
    if ($LASTEXITCODE -or $n -cnotmatch '^[0-9]{1,4}$') { exit 1 }
    [int]$n
}
$target = if ($counts[0] + $counts[1] -ge $counts[2]) { 'full' } else { 'open' }
afdata edit $file --expect /state --equals-text ($state.Trim('"')) --set /state --text $target
exit $LASTEXITCODE
""",
    "handoff": PS_KIT + r"""
if (!(Test-Afdata equals "$Root/request.json" /send --equals-json true)) { exit 0 }
$lane = afdata read --raw "$Root/request.json" /lane --require-type string
if ($LASTEXITCODE) { exit 1 }
if ($lane -ceq '"fast"') {
    Invoke-AfdataStep assert equals "$Root/approval.json" /approved --equals-json true
    $src = "$Root/fast"
} elseif ($lane -ceq '"slow"') {
    $src = "$Root/slow"
} else { exit 1 }
Invoke-AfdataStep assert equals "$src/info.json" /ready --equals-json true
'["payload.bin","receipt.txt"]' | afdata file stage --files - --root $src --leaf-only --destination "$Root/out" --require-count 2
exit $LASTEXITCODE
""",
    "join_parts": r"""param([string]$Root)
$ErrorActionPreference = 'Stop'
foreach ($file in 'first.bin', 'second.bin') {
    afdata file list $Root --name $file --require-count 1 | Out-Null
    if ($LASTEXITCODE) { exit 1 }
}
$a = [IO.File]::ReadAllBytes("$Root/first.bin")
$b = [IO.File]::ReadAllBytes("$Root/second.bin")
$out = [IO.File]::Open("$Root/bundle.bin", [IO.FileMode]::CreateNew)
try {
    $out.Write($a, 0, $a.Length)
    $out.Write($b, 0, $b.Length)
} finally { $out.Dispose() }
""",
}

# A shell kit is interpreter-specific. Use direct CLI calls for shared Unix controls.
UNIX = {
    "incident": r"""set -eu
[ "$#" -eq 1 ] && [ -n "$1" ] || exit 2
root=$1
ticket=$root/ticket.json
phase=$(afdata read --raw "$ticket" /phase --require-type string) || exit 1
case "$phase" in
    '"closed"') exit 0 ;;
    '"open"'|'"paged"') ;;
    *) exit 1 ;;
esac
critical=$(afdata bool equals "$root/signals.json" /critical --equals-json true --raw) || exit 1
case "$critical" in true|false) ;; *) exit 1 ;; esac
muted=$(afdata bool equals "$root/signals.json" /muted --equals-json true --raw) || exit 1
case "$muted" in true|false) ;; *) exit 1 ;; esac
target=open
if [ "$muted" = true ]; then
    :
elif [ "$critical" = true ]; then
    target=paged
else
    east=$(afdata bool equals "$root/east.json" /down --equals-json true --raw) || exit 1
    west=$(afdata bool equals "$root/west.json" /down --equals-json true --raw) || exit 1
    case "$east:$west" in
        true:true) target=paged ;;
        true:false|false:true|false:false) ;;
        *) exit 1 ;;
    esac
fi
if [ "$phase" = "\"$target\"" ]; then exit 0; fi
if [ "$target" = open ]; then afdata assert equals "$ticket" /acknowledged --equals-json true || exit 1; fi
afdata set "$ticket" /phase --expect /phase --equals-json "$phase" --text "$target"
""",
    "archive": r"""set -eu
[ "$#" -eq 1 ] && [ -n "$1" ] || exit 2
root=$1
policy=$root/policy.json
paused=$(afdata bool equals "$policy" /paused --equals-json true --raw) || exit 1
case "$paused" in
    true) exit 0 ;;
    false) ;;
    *) exit 1 ;;
esac
scope=$(afdata read --raw "$policy" /scope --require-type string) || exit 1
case "$scope" in
    '"team"') dir=$root/team ;;
    '"public"')
        afdata assert equals "$root/consent.json" /granted --equals-json true || exit 1
        dir=$root/public ;;
    *) exit 1 ;;
esac
rec=$(afdata bool equals "$policy" /recursive --equals-json true --raw) || exit 1
case "$rec" in
    true) afdata file list "$dir" --suffix .md --relative --recursive --replace --output-file "$root/index.json" ;;
    false) afdata file list "$dir" --suffix .md --relative --replace --output-file "$root/index.json" ;;
    *) exit 1 ;;
esac
""",
    "routing": r"""answer=$(afdata bool equals "$1/policy.json" /enabled --equals-json true --raw) || exit 1
case "$answer" in
    true) ;;
    false) exit 0 ;;
    *) exit 2 ;;
esac
answer=$(afdata bool equals "$1/primary.json" /healthy --equals-json true --raw) || exit 1
case "$answer" in
    true) source=primary ;;
    false) afdata assert equals "$1/backup.json" /healthy --equals-json true || exit 1
       source=backup ;;
    *) exit 2 ;;
esac
afdata query --directory "$1/$source" --suffix .json --require /live --type boolean --require /name --type nonempty-string --where /live --equals-json true --select /name --nonempty --sort --unique --replace --output-file "$1/routes.json"
""",
    "preview_bytes": r"""cd -- "$1" || exit 1
afdata file list . --name input.bin --require-count 1 >/dev/null || exit 1
[[ -f input.bin && ! -e preview.bin ]] || exit 1
head -c 17 input.bin > preview.bin
""",
    "handoff": r"""root=$1
answer=$(afdata bool equals "$root/request.json" /send --equals-json true --raw) || exit 1
case "$answer" in true) ;; false) exit 0 ;; *) exit 1 ;; esac
lane=$(afdata read --raw "$root/request.json" /lane --require-type string) || exit 1
case "$lane" in
    '"slow"') src=$root/slow ;;
    '"fast"')
        afdata assert equals "$root/approval.json" /approved --equals-json true || exit 1
        src=$root/fast ;;
    *) exit 1 ;;
esac
afdata assert equals "$src/info.json" /ready --equals-json true || exit 1
afdata file stage --files - --root "$src" --leaf-only --destination "$root/out" \
    --require-count 2 <<<'["payload.bin","receipt.txt"]'
""",
    "join_parts": r"""cd -- "$1" || exit 1
for f in first.bin second.bin; do
    afdata file list . --name "$f" --require-count 1 >/dev/null || exit 1
done
[[ ! -e bundle.bin ]] || exit 1
cat first.bin second.bin >bundle.bin
""",
    # In Zsh "path" is tied to PATH. Use an ordinary variable for the pointer.
    "tsv_edit": r"""ptr=$(afdata path --raw -- "$2" state) || exit 1
afdata set "$1/jobs.tsv" "$ptr" --id-at "" --id-field id --require-type string --text done
""",
}


def sources(platform):
    if platform == "windows":
        return POWERSHELL
    return {**{t: s.decode() for _, t, _, _, s in robust_review.controls()}, **UNIX}


def items(tasks, platform):
    refs = sources(platform)
    return [dict(task=t, script=refs[t], slot=i, model="control", arm="required", public=False, audit=a)
            for i, t in enumerate(tasks, 1) for a in (False, True)]


def verify(trials, binary, tasks, platform):
    references = items(tasks, platform)
    require(len(trials) == len(references), "Missing native controls")
    for row, result in zip(references, trials):
        verify_trial(row, result, binary, platform)


def verify_trial(row, result, binary, platform):
    encoding = "utf-8-sig" if platform == "windows" else "utf8"
    os_name, shell = {"linux": ("linux", "bash"), "mac": ("darwin", "zsh"),
                      "windows": ("win32", "powershell")}[platform]
    expected = dict(task=row["task"], script_sha256=robust.sha(row["script"].encode(encoding)))
    require(all(row[k] == result[k] for k in ("slot", "model", "arm", "task"))
            and result["platform"] == os_name and result["shell"] == shell
            and result.get("execution_mode") == ("audit_cli" if row["audit"] else None),
            "Mismatched reference replay")
    record = slim_record(result)
    require(check_cases(record, expected, binary), (platform, row["task"], record["errors"][:3]))
    require(not row["audit"] or windows_bench.operations(result), ("Missing reference operation", row["task"]))


def windows_replay(guest, folder, references, binary, jobs):
    """Cache only verified offline controls. Retain failures without skipping other tasks."""
    progress = folder / "reference-progress.json"
    latest = folder / "reference-latest.json"
    verified = {}
    for file in (progress, latest):
        for trial in load(file) if file.exists() else ():
            index = 2 * (trial["slot"] - 1) + int(trial.get("execution_mode") == "audit_cli")
            require(0 <= index < len(references), "Unexpected Windows control")
            try:
                verify_trial(references[index], trial, binary, "windows")
            except ValueError:
                continue
            verified[index] = trial
    pending = [i for i in range(len(references)) if i not in verified]
    failures = []
    for start in range(0, len(pending), jobs):
        indices = pending[start:start + jobs]
        batch = guest.batch([references[i] for i in indices], jobs)
        robust.save(latest, batch)
        for i, result in zip(indices, batch):
            try:
                verify_trial(references[i], result, binary, "windows")
            except ValueError as error:
                failures.append(str(error))
                print("Failed Windows reference", error, flush=True)
            else:
                verified[i] = result
        robust.save(progress, [verified[i] for i in sorted(verified)])
        print("Windows controls verified", len(verified), "/", len(references), flush=True)
    require(not failures, failures)
    return [verified[i] for i in range(len(references))]
