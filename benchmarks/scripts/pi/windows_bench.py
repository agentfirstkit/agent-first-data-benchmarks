"""Prepare the tools for a networkless Windows PowerShell replay."""

from contextlib import contextmanager
from io import BytesIO
import inspect
import json
import os
from pathlib import Path
import re
import shutil
import signal
import subprocess
import threading
import uuid
import zipfile

import checks
import exercises
import native_pi
from operation_audit import successful
import paired
import robust
import robust_cases
import run
from paired_evidence import LEGACY_NATIVE_WRITE_TARGETS, audit_counts, steps
from runner_billing import Ledger, preflight
from robust_results import check_cases, load, records, require, slim_record
import utm_guest

HERE = Path(__file__).resolve().parent
TARGET = "x86_64-pc-windows-gnu"
CC = "x86_64-w64-mingw32-gcc"
PYTHON = "https://www.python.org/ftp/python/3.13.9/python-3.13.9-embed-amd64.zip"


def build(path):
    path.mkdir(parents=True, exist_ok=True)
    archive = path / "python.zip"
    if not archive.exists():
        subprocess.run(["curl", "-fsSL", "--retry", "2", "--max-time", "120", PYTHON,
                        "-o", archive.with_suffix(".part")], check=True)
        archive.with_suffix(".part").replace(archive)
    require(robust.sha(archive.read_bytes()) == "91d828c2da3a029b41699e918674a0cb379c02cf20dab9c501306885f837402a",
            "Unexpected Python archive")
    target = path / "target"
    subprocess.run(["cargo", "build", "--locked", "--target", TARGET, "--bin", "afdata"],
                   env=dict(os.environ, CARGO_PROFILE_DEV_DEBUG="0", CARGO_TARGET_DIR=str(target),
                            CARGO_TARGET_X86_64_PC_WINDOWS_GNU_LINKER=CC, CC_x86_64_pc_windows_gnu=CC),
                   cwd=HERE.parents[2], check=True)
    shutil.copyfile(target / TARGET / "debug/afdata.exe", path / "afdata.exe")
    subprocess.run([CC, "-municode", "-O2", "-Wall", "-Werror", HERE / "audit_windows.c",
                    "-o", path / "audit.exe", "-Wl,--no-insert-timestamp"], check=True)

REFERENCES = {
    "reports": checks.REPORTS["powershell"],
    "replace": checks.REPLACE["powershell"],
    "csv_report": r"""param([string]$Root)
$ErrorActionPreference = 'Stop'
afdata query "$Root/jobs.csv" --require-column id --require-column state --require-column title --replace --where /state --equals-text ready --field id --at /id --field title --at /title --output-file "$Root/ready.json"
exit $LASTEXITCODE
""",
}


def package(path, card):
    stream = BytesIO()
    with zipfile.ZipFile(stream, "w", zipfile.ZIP_DEFLATED, compresslevel=3) as z:
        for name in ("afdata.exe", "audit.exe", "python.zip"):
            z.write(path / name, name)
        for file in sorted(HERE.parent.glob("*.py")):
            z.write(file, file.name)
        for file in ("windows_worker.py", "exercises.py"):
            z.write(HERE / file, file)
        z.write(card, "skill.md")
    return stream.getvalue()


def check_trial(trial, item):
    require(all(trial[k] == item[k] for k in ("task", "slot", "model", "arm"))
            and trial["platform"] == "win32" and trial["shell"] == "powershell"
            and trial.get("execution_mode") == ("audit_cli" if item["audit"] else None)
            and trial["script_sha256"] == robust.sha(item["script"].encode("utf-8-sig")),
            "Incorrect Windows trial")


class Grader:
    def __init__(self, vm, archive):
        self.vm = vm
        self.lock = threading.Lock()
        self.root = "C:\\Windows\\Temp\\afd-" + uuid.uuid4().hex
        print("Provisioning Windows grader", len(archive), "bytes", flush=True)
        self.push(".zip", archive)
        self.platform = json.loads(utm_guest.ps(vm, r"""
$d = '%s'
$spice = Get-Service vdservice -ErrorAction SilentlyContinue
if ($spice) {
    Stop-Service -InputObject $spice -Force
    if ((Get-Service vdservice).Status -ne 'Stopped') { throw 'SPICE agent still running' }
}
New-Item -Type Directory -Path $d, "$d\\py" | Out-Null
Set-Location -LiteralPath $d
tar.exe xf "$d.zip"
if ($LASTEXITCODE) { throw 'Bad test archive' }
tar.exe xf python.zip -C py
if ($LASTEXITCODE) { throw 'Bad Python archive' }
[ordered]@{OS=[Environment]::OSVersion.Version.ToString()
PowerShell=$PSVersionTable.PSVersion.ToString()
Python=(& .\py\python.exe --version)
CLI=(& .\afdata.exe --version)} | ConvertTo-Json -Compress
""" % self.root, timeout=120))
        print(self.platform, flush=True)
        require(self.platform["Python"] == "Python 3.13.9" and self.platform["CLI"], "Grader unavailable")

    def push(self, name, data):
        result = utm_guest.ctl("file", "push", self.vm, self.root + name, data=data, timeout=900, check=False)
        require(not result.returncode, result.stderr.decode(errors="replace")[:500])

    def batch(self, items, jobs=1):
        with self.lock:
            name = uuid.uuid4().hex
            self.push("\\" + name + ".json", json.dumps(items).encode())
            result = utm_guest.ctl("exec", self.vm, "--cmd", self.root + r"\py\python.exe", "-I", "-B",
                                   self.root + r"\windows_worker.py", name + ".json", str(jobs),
                                   timeout=1800, check=False)
            require(not result.returncode, (result.stdout + result.stderr).decode(errors="replace")[-1800:])
            result = utm_guest.ctl("file", "pull", self.vm, self.root + "\\" + name + ".out", timeout=90)
            trials = json.loads(result.stdout)
        require(len(trials) == len(items), "Wrong trial count")
        for trial, item in zip(trials, items):
            check_trial(trial, item)
        return trials


@contextmanager
def grader(base, path, card, *, journal=None):
    import ssh_guest
    archive = package(path, card)
    if ssh_guest.target():
        with ssh_guest.grader(archive) as guest:
            yield guest
        return
    with utm_guest.clone(base, journal=journal) as vm, utm_guest.boot(vm):
        yield Grader(vm, archive)


def verify_controls(trials, binary):
    n = len(REFERENCES)
    require(len(trials) == 2 * n, "Incomplete Windows reference checks")
    for index, (task, source) in enumerate(REFERENCES.items()):
        expected = dict(task=task, script_sha256=robust.sha(source.encode("utf-8-sig")))
        trial, probe = trials[index], trials[index + n]
        for result in (trial, probe):
            require(result["task"] == task and result["platform"] == "win32" and result["model"] == "control"
                    and result["binary_sha256"] == binary and result["script_sha256"] == expected["script_sha256"]
                    and result["arm"] == "required" and result["shell"] == "powershell", task)
        record = slim_record(trial)
        require(not trial.get("execution_mode") and check_cases(record, expected, binary),
                (task, record["errors"][:2]))
        require(probe.get("execution_mode") == "audit_cli"
                and len(probe["cases"]) == len(exercises.examples(task))
                and all(c["verdict"] == "pass" for c in probe["cases"]) and operations(probe), task)


def controls(guest, path):
    refs = [dict(task=k, script=s, slot=i, model="control", arm="required", audit=False, public=False)
            for i, (k, s) in enumerate(REFERENCES.items(), 1)]
    trials = guest.batch([*refs, *(dict(r, public=True, audit=True) for r in refs)], 4)
    verify_controls(trials, robust.sha((path / "afdata.exe").read_bytes()))
    robust.save(path / "controls.json", dict(platform=guest.platform, trials=trials))
    print("Windows controls passed", sum(len(t["cases"]) for t in trials), "cases", flush=True)


def calibrate(base, path):
    with grader(base, path, HERE.parents[2] / "skills/agent-first-data/SKILL.md") as guest:
        print(utm_guest.ps(guest.vm, r"""
$d = '%s'
$env:AFDATA_BIN = "$d\afdata.exe"
$env:PATH = "$d;" + $env:PATH
New-Item -Type Directory -Path "$d\steps" | Out-Null
Set-Location -LiteralPath "$d\steps"
& "$d\py\python.exe" -I -B "$d\windows_steps.py"
if ($LASTEXITCODE) { throw 'PowerShell shell checks failed' }
'PowerShell step checks passed'
""" % guest.root, timeout=120), flush=True)
        probe = dict(task="reports", slot=0, model="control", arm="plain", audit=False, public=True,
                     script="param($Root)\nWrite-Output '中文标记' < $null\n", trace=True)
        trial, = guest.batch([probe])
        case = trial["cases"][0]
        output = case.get("output", "")
        require(case["exit_code"] == 1 and "中文标记" in output and "candidate.ps1:2 " in output
                and "ParserError" in output and "\ufffd" not in output, "PowerShell error capture: " + output[:400])
        controls(guest, path)


def operations(trial):
    return successful(call for step in steps(trial) for call in step.get("calls", []))


class PowerShell:
    filename = "solution.ps1"
    guidance = ("Use Windows PowerShell 5.1 built-in cmdlets and .NET. No extra interpreters or modules. "
                "Write one standalone script. Keep validation and writes separate.")
    availability = ("The editor runs in a disposable Linux workspace. These programs are for exploration "
                    "only. Your submitted .ps1 runs in a separate Windows guest.")
    required = ("The Windows grader provides afdata.exe on PATH, with the same commands as in this workspace. "
                "Call it as afdata. " + native_pi.required_guidance(filename, "Windows PowerShell"))

    def __init__(self, path, guest, *, error_lines=True):
        self.binary = path / "afdata.exe"
        self.guest = guest
        self.error_lines = error_lines

    @staticmethod
    def encode(source):
        # Windows PowerShell 5.1 needs a BOM for non-ASCII UTF-8.
        return source.decode("utf-8-sig").encode("utf-8-sig")

    @staticmethod
    def prompt(task):
        return "\n\n".join((
            "Write one complete standalone Windows PowerShell 5.1 script. Use positional arguments.",
            inspect.getdoc(robust_cases.TASKS[task]),
            "All paths are inside ROOT. No network, installs, concurrent writers or external packages. "
            "Exit 0 on success. On invalid input exit nonzero with all files unchanged. "
            "Never modify unrelated files or leave temporary files.",
            paired.ROOT_CONDITIONS.replace("/bin/bash SCRIPT", "powershell.exe -NoProfile -File solution.ps1"),
            run.GUIDE, exercises.input_rules(task),
            "Save solution.ps1 as UTF-8. A UTF-8 BOM is supplied at submission. Bash is for scratch work. "
            "PowerShell is available only in the Windows grader. Your final message submits the script. "
            "If the public checks fail, you may repair while the inference budget lasts. Hidden tests give no "
            "feedback. Do not hardcode examples. Keep your final message short."))

    def review(self, args, task, arm, source, answer):
        if not source:
            return "Save a complete UTF-8 solution.ps1 under 65536 bytes.", [], None
        required = arm == "portable_afdata"
        item = dict(task=task, script=source.decode("utf-8-sig"), slot=0, model=args.model,
                    arm="required" if required else "plain", audit=required, public=True, trace=self.error_lines)
        trial, = self.guest.batch([item])
        calls = operations(trial)
        reason = native_pi.exception_reason(answer) if required and not calls else None
        failed = []
        for case in trial["cases"]:
            if case["verdict"] == "pass":
                continue
            failure = dict(case=case["name"], verdict=case["verdict"], exit=case["exit_code"])
            if self.error_lines:
                # Only send a bounded source location back to Pi. A raw guest
                # transcript may contain unrelated paths, user data or commands.
                match = re.search(r"\bcandidate\.ps1:([0-9]{1,5})\b", case.get("output", ""), re.IGNORECASE)
                if match and 1 <= int(match[1]) <= len(source.splitlines()):
                    failure["line"] = int(match[1])
                if case.get("runs"):
                    failure["step"] = case["runs"][-1]["name"]
            failed.append(failure)
        failure = None
        if failed:
            failure = ("Windows PowerShell public checks failed. Null writes means reject unchanged. "
                       "Repeat uses the same directory.\n" + json.dumps(failed) + "\n"
                       + json.dumps(exercises.public_payload(task))[:3200])
        if required and not calls and not reason:
            failure = (failure or "") + "\nNo successful afdata data operation observed. " + self.required
        return failure, calls, reason


def plans(models, work, count):
    for args in models:
        frozen = load(args.runs / "plan.json")
        args.runs = work / args.runs.parent.name / "runs"
        args.runs.mkdir(parents=True, exist_ok=True)
        tasks = args.study["tasks"][:count]
        require(set(tasks) <= REFERENCES.keys(), "Windows needs calibrated references for all requested tasks")
        path = args.runs / "plan.json"
        # The original pilot did not show Windows error locations. Never
        # change the information available partway through a registered run.
        error_lines = not path.exists() or load(path).get("public_error_lines", False)
        args.target = target = PowerShell(work, None, error_lines=error_lines)
        args.slots = [dict(row, prompt_sha256=robust.sha(target.prompt(row["task"]).encode()),
                           public_sha256=robust.sha(json.dumps(exercises.public_payload(row["task"]),
                                                              sort_keys=True).encode()))
                      for row in robust.plan(tasks, ["plain", "required"])]
        plan = dict(model=args.model, provider=args.upstream, slots=args.slots, limits=args.limits,
                    slot_budget_usd=args.slot_budget_usd, skill=frozen["skill"],
                    source_sha256=robust.sha(json.dumps(frozen, sort_keys=True).encode()),
                    guidance=target.guidance, required=target.required, availability=target.availability,
                    binaries={name: robust.sha((work / name).read_bytes()) for name in
                              ("afdata.exe", "audit.exe", "python.zip")})
        if error_lines:
            plan["public_error_lines"] = True
        if path.exists():
            require(load(path) == plan, "Changed Windows configuration")
        else:
            require(not list(args.runs.glob("slot-*")), "Missing Windows plan")
            robust.save(path, plan)


def submissions(models):
    for args in models:
        for row in args.slots:
            folder = args.runs / f"slot-{row['slot']:03d}"
            record = robust.completed_session(folder)
            require(all(record[k] == v for k, v in row.items()) and record["model"] == args.model,
                    "Unexpected session")
            if not record.get("script_sha256"):
                continue
            data = (folder / args.target.filename).read_bytes()
            require(robust.sha(data) == record["script_sha256"], "Submitted script changed")
            encoding = "utf-8-sig" if args.target.filename == PowerShell.filename else "utf8"
            item = dict(task=row["task"], model=args.model, slot=row["slot"], arm=row["condition"],
                        public=False, audit=False, script=data.decode(encoding))
            yield item
            if row["condition"] == "required":
                yield dict(item, audit=True)


def evaluate(dest, out, cmd):
    from runner import completed, schedule, setup, slot_folder
    require(cmd.tasks == 3, "Windows controls currently cover the three-task pilot")
    work = out / "windows"
    if (work / "trials.json").exists():
        return
    work.mkdir(exist_ok=True)
    if not list(work.glob("model-*/runs/plan.json")):
        build(work)
    models = list(setup(dest, cmd))
    plans(models, work, cmd.tasks)
    stop = dest / "pause"
    stop.unlink(missing_ok=True)
    for sig in (signal.SIGINT, signal.SIGTERM):
        signal.signal(sig, lambda *_: stop.touch())
    active = [a for a in models if any(not completed(slot_folder(a, row)) for row in a.slots)]
    key = Path(load(dest / "config.json")["key_file"])
    for args in models:
        provider = preflight(args, key) if args in active else load(args.runs / "endpoint.json")["provider_name"]
        args.ledger = Ledger(args, key, provider)
    card = models[0].skill / "SKILL.md"
    if active:
        with grader(cmd.windows_base, work, card) as guest:
            controls(guest, work)
            for args in active:
                args.target.guest = guest
            schedule(active, 0, cmd.tasks, cmd.jobs, stop.exists)
        if stop.exists():
            print("Paused. Repeat the same supplement command to resume.")
            return
    items = list(submissions(models))
    with grader(cmd.windows_base, work, card) as guest:
        require(load(work / "controls.json")["platform"] == guest.platform, "Changed Windows grader")
        print("Windows private checks", len(items), "trials", flush=True)
        trials = guest.batch(items, cmd.jobs)
        robust.save(work / "trials.json", trials)


def summarize(work):
    controls = load(work / "controls.json")
    binary_hash = robust.sha((work / "afdata.exe").read_bytes())
    verify_controls(controls["trials"], binary_hash)
    return paired_summary(work, "windows", "win32", "powershell", PowerShell.filename, "afdata.exe", binary_hash)


def before_first_write(events):
    """Completed replies before the one that asks Pi to write a file."""
    count = total = 0
    last = None
    for event in events:
        if "roundTokens" in event:
            last = event["roundTokens"]
            count += 1
            total += last
        if event.get("calls") and event.get("tool") == "write" and last is not None:
            return count - 1, total - last
    return None, None


def measurements(info, events, folder, audit, targets):
    """Charge all attempts, but measure the script in the final workspace."""
    turns = [event for event in events if "roundTokens" in event]
    for t in turns:
        require(t["input"] + t["cached"] + t["cacheWrite"] + t["output"] == t["roundTokens"],
                "Inconsistent token breakdown")
    required = info["condition"] == "required"
    trace = folder / ("portable_afdata.jsonl" if required else "portable_unix.jsonl")
    commands = [e["request"].get("command", "") for e in records(trace)
                if e["request"]["op"] in ("bash", "powershell")]
    requests, tokens = before_first_write(records(folder.with_suffix(".log")))
    counts = audit_counts(audit, targets) if audit is not None else {}
    return dict(input_tokens=sum(t["input"] for t in turns), cached_tokens=sum(t["cached"] for t in turns),
                cache_write_tokens=sum(t["cacheWrite"] for t in turns),
                tool_calls=sum(bool(e.get("calls")) for e in events), script_bytes=info.get("script_bytes"),
                help_requests=sum("--help" in c for c in commands), audited=int(audit is not None),
                prewrite_requests=requests, prewrite_tokens=tokens,
                audit_write_steps=counts.get("audit_write_steps"),
                audit_target_on_write=counts.get("audit_target_on_write"))


def paired_summary(work, name, platform, shell, filename, binary_name, binary_hash, *, evidence=None):
    from robust_costs import billed_turn, charge, totals
    from robust_progress import write_table

    trials = {}
    for trial in load(work / "trials.json"):
        key = (trial["model"], trial["slot"], trial.get("execution_mode"))
        require(key not in trials, "Duplicate native trial")
        trials[key] = trial
    sessions = []
    seen = set()
    for runs in sorted(work.glob("model-*/runs")):
        plan = load(runs / "plan.json")
        model = plan["model"]
        require(plan["binaries"][binary_name] == binary_hash, "Changed native executable")
        require(load(runs / "endpoint.json")["tag"] == plan["provider"], "Changed native endpoint")
        provider = load(runs / "endpoint.json")["provider_name"]
        require(not list(runs.glob("slot-*/pending.json")), "Unsettled request")

        def receipt(identity, turn):
            item = load(runs / "receipts" / (robust.sha(identity.encode()) + ".json"))
            require(item["provider_name"] == provider, "Wrong provider")
            return charge(turn, item)

        for row in plan["slots"]:
            slot, required = row["slot"], row["condition"] == "required"
            folder = runs / f"slot-{slot:03d}"
            info = robust.completed_session(folder)
            require(all(info[k] == v for k, v in row.items()) and info["model"] == model
                    and info["upstream"] == plan["provider"]
                    and robust.sha((folder / "prompt.txt").read_bytes()) == row["prompt_sha256"],
                    "native session mismatch")
            events = [t for log in runs.rglob(folder.name + ".log") for t in records(log)]
            usage = [billed_turn(t, receipt, seen) for t in events if "roundTokens" in t]
            used, read, saved, errors = [], False, False, []
            audit = None
            delivered = info["outcome"] == "submitted"
            digest = info.get("script_sha256")
            if digest:
                require(digest == robust.sha((folder / filename).read_bytes()), "Changed script")
                binary = plan["binaries"][binary_name] if required else None
                for mode in ([None, "audit_cli"] if required else [None]):
                    trial = trials.pop((model, slot, mode))
                    require(trial["arm"] == row["condition"] and trial["platform"] == platform
                            and trial["shell"] == shell, "Wrong platform or treatment")
                    record = slim_record(trial)
                    passed = check_cases(record, info, binary)
                    if mode:
                        used = operations(trial)
                        audit = trial
                    else:
                        saved, errors = passed, record["errors"]
            if required:
                read = any(e["request"]["op"] == "read"
                           and e["request"]["path"] == "agent/skills/agent-first-data/SKILL.md"
                           and "result" in e["reply"] for e in records(folder / "portable_afdata.jsonl"))
            require(usage and all(t is not None for t in usage), "Incomplete usage")
            exception = bool(info["reviews"] and info["reviews"][-1].get("exception"))
            require(not delivered or (digest and info["reviews"][-1]["passed"]
                    and info["reviews"][-1]["sha256"] == digest), "Unverified delivery")
            sessions.append(dict(model=model, task=row["task"], condition=row["condition"], slot=slot,
                                 script_sha256=digest, delivered=int(delivered), saved=int(saved),
                                 passed=int(saved and delivered), outcome=info["outcome"],
                                 read_skill=int(read) if required else None, used=int(bool(used)) if required else None,
                                 exception=int(exception) if required else None,
                                 operations=json.dumps(sorted(set(used))) if required else None,
                                 listing_only=int(set(used) == {"list"}) if required else None,
                                 damage=int(any(e["verdict"] == "damage" for e in errors)),
                                 failures=len(errors), first_failure=errors[0]["verdict"] if errors else None,
                                 first_case=errors[0]["case"] if errors else None, lines=info.get("lines"),
                                 seconds=info["seconds"],
                                 repairs=max(0, len(info["reviews"]) - 1), **totals(usage)))
            if evidence:
                sessions[-1].update(evidence(folder, plan, info))
            if "selection" in plan:
                targets = plan.get("write_targets", LEGACY_NATIVE_WRITE_TARGETS)
                sessions[-1].update(measurements(info, events, folder, audit, targets))
    require(sessions and not trials, "Unexpected native trials")
    write_table(work.parent / (name + ".csv"), sessions)
    print(name, sum(s["passed"] for s in sessions), "/", len(sessions), "passed", flush=True)
    return sessions


def diagnose(base, dest, task=None, scripts=None):
    """Replay the most recent rejected draft per slot in a new, offline VM."""
    work = dest / "supplements/3/windows"
    card = Path(load(dest / "config.json")["controls"]) / "agent-first-data/SKILL.md"
    items = []
    plans = sorted(work.glob("model-*/runs"))
    require(plans, "No frozen Windows plans")
    for runs in plans:
        plan = load(runs / "plan.json")
        require(all(robust.sha((work / name).read_bytes()) == plan["binaries"][name]
                    for name in ("afdata.exe", "audit.exe", "python.zip")), "Changed Windows tools")
        if scripts:
            continue
        for slot in plan["slots"]:
            folder = runs / f"slot-{slot['slot']:03d}"
            log = folder.with_suffix(".log")
            if not log.exists():
                continue
            rejected = [r["submission"] for r in records(log) if r.get("passed") is False and "submission" in r]
            if not rejected:
                continue
            draft = folder / f"draft-{rejected[-1]}.ps1"
            if draft.is_file():
                items.append(dict(task=slot["task"], model=plan["model"], slot=slot["slot"], arm=slot["condition"],
                                  audit=slot["condition"] == "required", public=True, trace=True,
                                  script=draft.read_bytes().decode("utf-8-sig")))
    if scripts:
        require(task in REFERENCES, "Task has no Windows reference")
        for slot, script in enumerate(scripts, 1):
            require(script.suffix == ".ps1" and not script.is_symlink() and script.is_file()
                    and script.stat().st_size <= 65539, "Expected a local PowerShell candidate")
            items.append(dict(task=task, model="diagnostic", slot=slot, arm="required", audit=True,
                              public=True, trace=True, script=script.read_bytes().decode("utf-8-sig")))
    require(items, "No rejected PowerShell drafts")
    with grader(base, work, card) as guest:
        results = guest.batch(items, 4)
    path = work.parent / ("windows-replay.json" if scripts else "windows-diagnostics.json")
    robust.save(path, results)
    print("Public draft traces", len(results), path)
