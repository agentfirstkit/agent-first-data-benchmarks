"""Run paired afdata tasks in offline Linux guests with one coordinated ledger per model."""

import argparse
from concurrent.futures import ThreadPoolExecutor, as_completed
from contextlib import contextmanager
import fcntl
import os
from pathlib import Path
import signal
import subprocess
import sys
import tempfile
import threading
from types import SimpleNamespace
import uuid

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE.parent)]
import native_pi
import robust
import robust_costs
import robust_external
import robust_review
from robust_results import load, records, require
from runner_billing import Gateway, Ledger, preflight
import runner_report
import tart_vm

STUDY = HERE.parent / "portable/standard/study.json"
STAGES = (3, 11, 41)


@contextmanager
def exclusive(dest):
    dest.mkdir(mode=0o700, parents=True, exist_ok=True)
    with (dest / "controller.lock").open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise ValueError("Another controller is running in this directory")
        yield


def setup(dest, cmd):
    path = dest / "config.json"
    require(cmd.config or path.exists(), "A new experiment requires --config PATH")
    if cmd.config:
        config = load(cmd.config)
        if path.exists():
            require(config == load(path), "Configuration changed")
        else:
            require(not (set(dest.iterdir()) - {dest / "controller.lock"}), "Use a new private directory")
            robust.save(path, config)
    config = load(path)
    require(set(config) == {"sdk", "terminal", "inputs", "controls", "key_file"}
            and all(Path(v).is_absolute() for v in config.values()), "Expected five absolute paths")
    marker = dest / "run.json"
    smoke = cmd.action == "smoke"
    archive = dest / "pi.tar"
    runtime = os.environ["CONTAINER_BIN"]
    if not marker.exists():
        require(cmd.action != "resume" and not list(dest.glob("model-*")), "Missing frozen configuration")
        if not archive.exists():
            native_pi.bundle(runtime, Path(config["sdk"]), archive)
        robust.save(marker, dict(config=config, smoke=smoke, runtime=runtime, study=load(STUDY),
                                 archive_sha256=robust.sha(archive.read_bytes())))
    run = load(marker)
    require(run == dict(config=config, smoke=smoke, runtime=runtime, study=load(STUDY),
                        archive_sha256=robust.sha(archive.read_bytes())), "Changed run, runtime or Pi archive")
    root = Path(config["controls"])
    group = run["study"]["cohorts"]["fixed"]
    for i, (model, label) in enumerate(group["models"].items(), 1):
        if smoke and i > 1:
            break
        runs = dest / f"model-{i}" / "runs"
        runs.mkdir(parents=True, exist_ok=True)
        endpoint = run["study"]["providers"][model]
        study = dict(tasks=run["study"]["tasks"], providers={model: endpoint},
                     cohorts=dict(fixed=dict(group, models={model: label}, conditions=["unix", "required"])))
        args = SimpleNamespace(runtime=runtime, sdk=Path(config["sdk"]), inputs=Path(config["inputs"]),
            root=Path(config["terminal"]), linux=root / "afdata-linux", controls=[root / "linux.jsonl"],
            skill=root / "agent-first-data", limits=robust.DEFAULT_LIMITS, model=model, upstream=endpoint,
            slots=list(robust.plan(study["tasks"], robust.cohort(study, model)["conditions"])),
            platforms=("linux",), archive=archive, study=study, slot_budget_usd=group["slot_budget_usd"],
            runs=runs, label=label, smoke=smoke)
        args.calibration = robust.calibration(args, None)
        frozen = robust.freeze(args)
        frozen["native_pi"] = dict(platforms=list(args.platforms), required=native_pi.REQUIRED,
            availability=native_pi.AVAILABILITY, flags=native_pi.FLAGS, archive_sha256=run["archive_sha256"],
            stages=list(STAGES), smoke=smoke, image=os.environ.get("AFDATA_RUST_IMAGE", "rust:1.100.1-trixie"))
        for name, data in (("plan.json", frozen), ("upstream.json", dict(model=model, provider=endpoint, first=1))):
            target = runs / name
            if target.exists():
                require(load(target) == data, f"Changed frozen inputs for {label}")
            else:
                require(not list(runs.glob("slot-*")), "Missing plan for existing sessions")
                robust.save(target, data)
        args.target = native_pi.Bash(args)
        args.slots = frozen["slots"]
        yield args


def slot_folder(args, row):
    return args.runs / f"slot-{row['slot']:03d}"


def completed(folder):
    if (folder / "session.json").exists():
        robust.completed_session(folder)
        return True
    return False


def sample(args, row):
    folder = slot_folder(args, row)
    if completed(folder):
        return
    if folder.exists() or folder.with_suffix(".log").exists():
        require(not (folder / "pending.json").exists(), "Unsettled request")
        archive = args.runs / "interrupted" / uuid.uuid4().hex
        archive.mkdir(parents=True)
        for path in (folder, folder.with_suffix(".log")):
            if path.exists():
                path.rename(archive / path.name)
    folder.mkdir()
    transport = None
    if args.smoke:
        import runner_smoke
        transport = getattr(args, "fixture", runner_smoke.provider)(args, row)
    gateway = Gateway(args.ledger, folder, row, transport)
    label = f"{args.label} [offline simulation]" if args.smoke else args.label
    print(label, row["task"], row["condition"], "started", flush=True)
    getattr(args, "session", native_pi.run_slot)(args, row, folder, gateway)
    result = robust.completed_session(folder)
    amount = "no charge" if args.smoke else "$" + result["spend"]["session_usd"]
    print(label, row["task"], row["condition"], result["outcome"], amount, flush=True)


def schedule(models, first, last, jobs, paused, on_ready=None, on_failure=None):
    """A work item is a pair. Preserve its registered order, interleave models."""
    failed = threading.Event()

    def pair(args, index):
        for row in args.slots[2 * index:2 * index + 2]:
            if failed.is_set() or paused():
                return
            try:
                sample(args, row)
            except BaseException:
                failed.set()
                if on_failure:
                    on_failure()
                raise

    with ThreadPoolExecutor(max_workers=jobs) as pool:
        remaining = {a.model: last - first for a in models}
        futures = {pool.submit(pair, a, index): a for index in range(first, last) for a in models}
        grading = []
        for future in as_completed(futures):
            future.result()
            args = futures[future]
            remaining[args.model] -= 1
            if on_ready and remaining[args.model] == 0 and not failed.is_set() and not paused():
                grading.append(pool.submit(on_ready, args, first, last))
        for future in as_completed(grading):
            future.result()


def grade_linux(args, manifest, path):
    # Ship the exact calibrated binary and the same reviewed guest bundle used
    # for portable tasks. No compiler or platform VM is needed for replay.
    with robust.pilot.linux(args.runtime) as guest, path.with_suffix(".tmp").open("wb") as out:
        # Interactive container stdin can truncate large archives. Copy the closed
        # tar stream before starting the grader, as for agent provisioning.
        with tempfile.NamedTemporaryFile() as archive:
            skill = getattr(args, "skill", None)
            tart_vm.bundle(archive, args.linux, manifest, skill and skill / "SKILL.md",
                           skill and skill / "references/guarded.md")
            subprocess.run([args.runtime, "cp", archive.name, guest[-1] + ":/tmp/review.tar.gz"],
                           check=True, timeout=120, stdout=subprocess.DEVNULL)
        subprocess.run([*robust.transfer.admin(guest), "/bin/sh", "-ec",
                        'mkdir -p /work/src && cd /work/src && tar xzf /tmp/review.tar.gz '
                        '&& export AFDATA_BIN=$PWD/afdata && exec python3 -B benchmarks/scripts/guest.py reviewed'],
                       stdin=subprocess.DEVNULL, stdout=out, check=True)
    require(len(list(records(path.with_suffix(".tmp")))) == len(load(manifest)), "Incomplete Linux replay")
    path.with_suffix(".tmp").replace(path)


def checkpoint(args, first, last):
    root = args.runs.parent
    batch = root / f"batch-{last}"
    grades = root / f"batch-{last}.jsonl"
    manifest = batch / "review.json"
    if not manifest.exists():
        with tempfile.TemporaryDirectory(dir=root) as tmp:
            folder = Path(tmp) / "batch"
            robust_review.materialize(folder, robust_review.candidates(args.runs, first * 2 + 1, last * 2),
                                      True, with_keys=True, audit_all=True)
            folder.rename(batch)
    if load(manifest) and not grades.exists():
        grade_linux(args, manifest, grades)
    args.out = root / "external"
    args.out.mkdir(exist_ok=True)
    for row in args.slots[2 * first:2 * last]:
        if row["task"] in robust.EXTERNAL:
            for suite in ("original", "layout"):
                if not (args.out / f"{row['slot']:03d}-{row['task']}-{suite}.json").exists():
                    robust_external.grade(args, row, suite)
    out = root / f"results-{last}"
    if not out.exists():
        with tempfile.TemporaryDirectory(dir=root) as tmp:
            result = Path(tmp) / "snapshot"
            robust_costs.export_snapshot(SimpleNamespace(runs=[args.runs], grades=sorted(root.glob("batch-*.jsonl")),
                                                        out=result, key_file=None))
            require(robust_costs.check_snapshot(result) == 2 * last, "Incomplete checkpoint")
            result.rename(out)
    print(args.label, "verified", out, flush=True)
    return out


def scope(dest, cmd):
    """A plain resume never expands a pilot into a full paid campaign."""
    if cmd.action == "smoke":
        return (1,)
    path = dest / "scope.json"
    prior = load(path)["tasks"] if path.exists() else (3 if cmd.action == "resume" else 41)
    if cmd.pilot:
        require(prior == 3 or cmd.action == "start", "Cannot reduce a full campaign to a pilot")
        prior = 3
    if cmd.full:
        prior = 41
    require(prior in (3, 41), "Unexpected campaign scope")
    robust.save(path, dict(tasks=prior))
    return tuple(n for n in STAGES if n <= prior)

def execute(cmd):
    if cmd.action in ("series", "analyze", "external"):
        import series
        if cmd.action == "analyze" or getattr(cmd, "plan", False):
            return series.execute(cmd)
        with exclusive(cmd.directory.resolve()):
            return series.execute(cmd)
    if cmd.action == "native":
        import desktop
        desktop.execute(cmd)
        return
    if cmd.action == "supplement":
        import supplement
        with exclusive(cmd.directory.resolve()):
            supplement.run(cmd)
        return
    if cmd.action == "windows-check":
        import utm_guest
        if cmd.diagnose:
            import windows_bench
            windows_bench.diagnose(cmd.base, cmd.diagnose.resolve(), cmd.task, cmd.script)
        elif cmd.prepare:
            import windows_bench
            windows_bench.build(cmd.prepare.resolve())
            windows_bench.calibrate(cmd.base, cmd.prepare.resolve())
        else:
            utm_guest.check(cmd.base)
        return
    dest = cmd.directory.resolve()
    if (dest / "native.json").is_file() and cmd.action in ("status", "start", "resume", "report"):
        import desktop
        if cmd.action == "status":
            return desktop.status(dest)
        if cmd.action in ("start", "resume"):
            require(not cmd.full and not cmd.pilot and not getattr(cmd, "config", None),
                    "Use the registered native scope")
        if cmd.action == "start":
            require(not any(dest.glob("*/model-*/runs/slot-*")), "Existing sessions. Use resume.")
        platforms = [name for name in ("linux", "mac", "windows") if any((dest / name).glob("model-*/runs/plan.json"))]
        require(platforms, "No registered native plan. Start with the native command.")
        if "selection" in load(dest / "native.json"):
            require(len(platforms) == 3, "Incomplete preparation. Repeat native --prepare.")
        return desktop.execute(SimpleNamespace(
            directory=dest, platform="both" if len(platforms) > 1 else platforms[0], jobs=cmd.jobs,
            source=None, windows_base=None, mac_base=None, prepare=False, smoke=False, cleanup=False,
            report=cmd.action == "report"))
    if cmd.action in ("report", "status"):
        runner_report.report(dest, cmd.action == "report")
        if (dest / "supplements").is_dir():
            import supplement
            supplement.status(dest, cmd.action == "report")
        return
    stop = dest / "pause"
    if cmd.action == "pause":
        if (dest / "native.json").is_file():
            for name in ("linux", "mac", "windows"):
                if (dest / name).is_dir():
                    (dest / name / "pause").touch()
            print("Native pause requested. Active sessions will settle before exit.")
            return
        require((dest / "run.json").is_file(), "Unknown run")
        stop.touch()
        print("Pause requested. Active sessions will settle before exit.")
        return
    with exclusive(dest):
        models = list(setup(dest, cmd))
        if cmd.action == "prepare":
            print("Linux plans ready.", dest)
            return
        if cmd.action == "start":
            require(not any(list(a.runs.glob("slot-*")) for a in models), "Use resume for existing work")
        if cmd.action == "resume":
            stop.unlink(missing_ok=True)
        signal.signal(signal.SIGINT, lambda *_: stop.touch())
        signal.signal(signal.SIGTERM, lambda *_: stop.touch())
        stages = scope(dest, cmd)
        first = 0
        for end in stages:
            active = [a for a in models if not (a.runs.parent / f"results-{end}").exists()]
            for args in active:
                missing = any(not completed(slot_folder(args, r)) for r in args.slots[first * 2:end * 2])
                key = None if args.smoke else Path(load(dest / "config.json")["key_file"])
                if args.smoke:
                    provider = "offline"
                elif missing:
                    provider = preflight(args, key)
                else:
                    provider = load(args.runs / "endpoint.json")["provider_name"]
                args.ledger = Ledger(args, key, provider)
            schedule(active, first, end, cmd.jobs, stop.exists, checkpoint)
            if stop.exists():
                print("Paused after active sessions settled.")
                runner_report.report(dest, True)
                break
            for args in models.copy():
                result = args.runs.parent / f"results-{end}"
                require(robust_costs.check_snapshot(result) == end * 2, "Incorrect stage size")
                reason = runner_report.gate(runner_report.rows(result))
                if reason:
                    print(args.label, reason)
                    models.remove(args)
            runner_report.report(dest, True)
            if not models:
                break
            first = end


def main():
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="action", required=True)
    for name in ("start", "resume", "prepare", "pause", "status", "report", "smoke"):
        sub = commands.add_parser(name)
        sub.add_argument("directory", type=Path)
        sub.set_defaults(config=None, jobs=8, pilot=False, full=False)
        if name in ("start", "prepare", "smoke"):
            sub.add_argument("--config", type=Path)
        if name in ("start", "resume"):
            limits = sub.add_mutually_exclusive_group()
            if name == "resume":
                limits.add_argument("--full", action="store_true", help="Extend an authorized pilot to all 41 tasks")
            limits.add_argument("--pilot", action="store_true", help="Stop after the first three paired tasks per model")
            sub.add_argument("--jobs", type=int, default=8, help="Concurrent task pairs across models [8]")
    check = commands.add_parser("windows-check", help="Verify a disposable UTM Windows template")
    check.add_argument("--base", required=True)
    action = check.add_mutually_exclusive_group()
    action.add_argument("--prepare", type=Path)
    action.add_argument("--diagnose", type=Path, help="Replay rejected public drafts privately, without inference")
    check.add_argument("--task", help="Task for a private public-case replay")
    check.add_argument("--script", type=Path, action="append", help="Replay a local .ps1 with afdata, repeatable")
    check.set_defaults(jobs=1)
    replay = commands.add_parser("supplement", help="Run platform checks for a paired checkpoint")
    replay.add_argument("directory", type=Path)
    replay.add_argument("--tasks", type=int, choices=STAGES, default=3)
    replay.add_argument("--diagnose-mac", action="store_true", help="Trace first macOS failure in a fresh clone")
    replay.add_argument("--windows-base", help="Sample and grade the PowerShell pilot on a stopped UTM template")
    replay.add_argument("--jobs", type=int, default=8)
    replay.set_defaults(config=None)
    native = commands.add_parser("native", help="Run paired native Pi sessions on the requested systems")
    native.add_argument("directory", type=Path)
    native.add_argument("--source", type=Path, help="Completed Linux pilot with calibrated binaries")
    native.add_argument("--windows-base", help="Stopped UTM test template")
    native.add_argument("--builds", type=Path, help="Use afdata-linux, afdata-mac and windows-check assets from DIR")
    native.add_argument("--mac-base", help="Tart template [afdata-macos]")
    native.add_argument("--platform", choices=("mac", "windows", "both"), default="both")
    native.add_argument("--jobs", type=int, default=8)
    native.add_argument("--model", action="append", help="Select a registered model for a new native range (repeatable)")
    selection = native.add_mutually_exclusive_group()
    selection.add_argument("--probe", nargs=2, metavar=("MODEL", "TASK"),
                           help="Run only one required session on one platform with the workspace Skill")
    selection.add_argument("--tasks", nargs=2, type=int, metavar=("FIRST", "LAST"),
                           help="Freeze an inclusive 1-based range for Linux, macOS and Windows together")
    modes = native.add_mutually_exclusive_group()
    for mode in ("prepare", "smoke", "report", "cleanup"):
        modes.add_argument("--" + mode, action="store_true")
    import series
    series.register(commands)
    cmd = parser.parse_args()
    if cmd.action == "windows-check" and (cmd.task or cmd.script) and not (cmd.diagnose and cmd.task and cmd.script):
        parser.error("Local PowerShell replays require --diagnose DIR, --task and --script")
    if cmd.jobs <= 0:
        parser.error("--jobs must be positive")
    execute(cmd)


if __name__ == "__main__":
    main()
