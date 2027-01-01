"""Run or summarize independent native ranges without duplicating paid sessions."""

import csv
from decimal import Decimal
from pathlib import Path
from types import SimpleNamespace

import desktop
from robust_results import load, require


def register(commands):
    for name in ("series", "analyze", "external"):
        help_text = {"series": "Run missing native pairs",
                     "analyze": "Summarize completed native ranges offline",
                     "external": "Run Linux-only external tasks"}[name]
        parser = commands.add_parser(name, help=help_text)
        parser.add_argument("directory", type=Path)
        if name != "external":
            parser.add_argument("--tasks", type=int, nargs=2, required=True, metavar=("FIRST", "LAST"))
        parser.add_argument("--model", action="append", help="Registered model ID (repeatable)")
        parser.set_defaults(jobs=6, prepare=False, plan=False, skip_unsupported=False, unix_only=False)
        if name in ("series", "external"):
            parser.add_argument("--jobs", type=int, default=6)
        if name == "series":
            parser.add_argument("--skip-unsupported", action="store_true",
                                help="Skip tasks without three-platform native controls")
            parser.add_argument("--unix-only", action="store_true",
                                help="Run only Linux and macOS platforms (leave Windows pending)")
            mode = parser.add_mutually_exclusive_group()
            mode.add_argument("--plan", action="store_true", help="Show coverage and cost without sampling")
            mode.add_argument("--prepare", action="store_true", help="Calibrate without sampling")
        if name == "external":
            parser.add_argument("--prepare", action="store_true", help="Calibrate Linux external controls without sampling")


def index(root, anchor):
    entries = {}
    for path in sorted(root.glob("q[0-9]*/native.json")):
        cfg = load(path)
        scope = cfg.get("selection")
        if not scope:
            continue
        for key in ("source", "asset_hashes", "skill_manifest", "mac_base", "windows_base"):
            require(cfg[key] == anchor[key], f"Different {key} in {path}")
        study = cfg["study"]
        require(study["tasks"] == anchor["study"]["tasks"], "Different task order")
        require(scope == desktop.selection(study, (scope["first"], scope["last"])), "Changed task range")
        for model in study["cohorts"]["fixed"]["models"]:
            for number in range(scope["first"], scope["last"] + 1):
                key = number, model
                require(key not in entries, f"Overlapping experiments for {key}")
                entries[key] = path.parent
    return entries


def read_rows(folder, study, number, model):
    task = study["tasks"][number - 1]
    rows = []
    for platform in desktop.SYSTEMS:
        with (folder / (platform + ".csv")).open(encoding="utf8", newline="") as stream:
            pair = [dict(r, platform=platform) for r in csv.DictReader(stream)
                    if r["model"] == model and r["task"] == task]
        require(len(pair) == 2 and {r["condition"] for r in pair} == {"plain", "required"},
                f"Missing pair in {folder} for {task} {model} {platform}")
        rows.extend(pair)
    return rows


def summarize(rows):
    def cost(group):
        return sum((Decimal(r["total_usd"]) for r in group), Decimal(0))

    print("|模型|平台|组别|交付|严格通过|损坏|费用 USD|共同通过|共同通过费用 USD|Token|脚本行数|帮助次数|")
    print("|---|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|")
    for model in sorted({r["model"] for r in rows}):
        for platform in (*desktop.SYSTEMS, "全部"):
            sample = [r for r in rows if r["model"] == model and platform in ("全部", r["platform"])]
            failed = {(r["platform"], r["task"]) for r in sample if r["passed"] != "1"}
            for arm in ("plain", "required"):
                group = [r for r in sample if r["condition"] == arm]
                paired = [r for r in group if (r["platform"], r["task"]) not in failed]
                def total(field):
                    return sum(int(r[field] or 0) for r in group)
                print(f"|{model}|{platform}|{arm}|{total('delivered')}/{len(group)}|"
                      f"{total('passed')}/{len(group)}|{total('damage')}|{cost(group):.6f}|"
                      f"{len(paired)}|{cost(paired):.6f}|{total('tokens')}|{total('lines')}|{total('help_requests')}|")


def execute_external(cmd):
    import native_pi
    import robust
    import robust_external
    import runner
    from runner_billing import Ledger, preflight

    root = cmd.directory.resolve()
    anchor = load(root / "q1/native.json")
    source = Path(anchor["source"])
    src_cfg = load(source / "config.json")
    src_run = load(source / "run.json")
    src_plan = load(source / "model-1/runs/plan.json")
    pilot = anchor.get("pilot_study", anchor["study"])
    models = cmd.model or list(anchor["study"]["cohorts"]["fixed"]["models"])
    study = desktop.model_study(pilot, models)
    tasks = [t for t in study["tasks"] if t in robust.EXTERNAL]
    require(tasks, "No external tasks in study")

    dest = root / "external-linux"
    dest.mkdir(mode=0o700, parents=True, exist_ok=True)
    linux_bin = Path(anchor["builds"]) / "afdata-linux"
    skill_dir = root / "q1/skills/agent-first-data"
    key_file = Path(src_cfg["key_file"])
    ctrl_dir = dest / "controls"
    ctrl_dir.mkdir(exist_ok=True)

    # Free control calibration for the 4 Linux external tasks.
    ctrl_args = SimpleNamespace(runtime=src_run["runtime"], root=Path(src_cfg["terminal"]),
                                inputs=Path(src_cfg["inputs"]), linux=linux_bin, out=ctrl_dir)
    for task in tasks:
        for suite in ("original", "layout"):
            out_file = ctrl_dir / f"000-{task}-{suite}.json"
            if not out_file.exists():
                robust_external.grade(ctrl_args, dict(slot=0, condition="control", task=task, dataset="external"), suite)
            rec = load(out_file)
            require(rec["passed"], f"External control failed: {task} {suite}")
    print("External Linux controls passed:", len(tasks) * 2, flush=True)
    if cmd.prepare:
        return

    model_args = []
    for i, model in enumerate(models, 1):
        label = study["cohorts"]["fixed"]["models"][model]
        endpoint = study["providers"][model]
        runs = dest / f"model-{i}" / "runs"
        runs.mkdir(parents=True, exist_ok=True)
        args = SimpleNamespace(
            runtime=src_run["runtime"], sdk=Path(src_cfg["sdk"]), inputs=Path(src_cfg["inputs"]),
            root=Path(src_cfg["terminal"]), linux=linux_bin, skill=skill_dir,
            limits=robust.DEFAULT_LIMITS, model=model, upstream=endpoint,
            platforms=("linux",), archive=source / "pi.tar", study=study,
            slot_budget_usd=study["cohorts"]["fixed"]["slot_budget_usd"],
            runs=runs, label=label, smoke=False,
            calibration=dict(pi=src_plan["calibration"]["pi"]),
        )
        slots = list(robust.plan(tasks, ["unix", "required"]))
        for row in slots:
            row["prompt_sha256"] = robust.sha(robust.prompts_for(args, row["task"])[1].encode())
        args.slots = slots
        args.target = native_pi.Bash(args)
        frozen = dict(model=model, provider=endpoint, slots=slots, limits=args.limits,
                      slot_budget_usd=args.slot_budget_usd,
                      skill=desktop.skill_manifest(skill_dir),
                      linux_sha256=robust.sha(linux_bin.read_bytes()),
                      pi=args.calibration["pi"])
        for name, data in (("plan.json", frozen), ("upstream.json", dict(model=model, provider=endpoint, first=1))):
            target = runs / name
            if target.exists():
                require(load(target) == data, f"Changed frozen external inputs for {label}")
            else:
                require(not list(runs.glob("slot-*")), "Missing plan for existing external sessions")
                robust.save(target, data)
        model_args.append(args)

    for args in model_args:
        active = any(not runner.completed(runner.slot_folder(args, r)) for r in args.slots)
        provider = preflight(args, key_file) if active else load(args.runs / "endpoint.json")["provider_name"]
        args.ledger = Ledger(args, key_file, provider)

    stop = dest / "pause"
    stop.unlink(missing_ok=True)
    runner.schedule(model_args, 0, len(tasks), cmd.jobs, stop.exists)

    # Grade all completed external sessions offline.
    rows = []
    for args in model_args:
        args.out = args.runs.parent / "external"
        args.out.mkdir(exist_ok=True)
        for row in args.slots:
            folder = runner.slot_folder(args, row)
            if not runner.completed(folder):
                continue
            info = robust.completed_session(folder)
            passed_all = True
            for suite in ("original", "layout"):
                out_file = args.out / f"{row['slot']:03d}-{row['task']}-{suite}.json"
                if not out_file.exists():
                    robust_external.grade(args, row, suite)
                rec = load(out_file)
                passed_all = passed_all and bool(rec["passed"])
            spend = info.get("spend", {})
            rows.append(dict(
                model=args.model, task=row["task"], condition=row["condition"],
                delivered=int(info.get("outcome") == "submitted"),
                passed=int(info.get("outcome") == "submitted" and passed_all),
                total_usd=spend.get("session_usd", "0"),
                tokens=spend.get("tokens", 0),
                lines=info.get("lines", 0),
                seconds=info.get("seconds", 0),
            ))
    csv_path = dest / "linux.csv"
    with csv_path.open("w", encoding="utf8", newline="") as out:
        writer = csv.DictWriter(out, fieldnames=["model", "task", "condition", "delivered", "passed", "total_usd", "tokens", "lines", "seconds"])
        writer.writeheader()
        writer.writerows(rows)
    print("External Linux complete:", len(rows), "sessions graded ->", csv_path, flush=True)


def execute(cmd):
    if cmd.action == "external":
        return execute_external(cmd)
    root = cmd.directory.resolve()
    anchor = load(root / "q1/native.json")
    source = Path(anchor["source"])
    pilot = anchor.get("pilot_study", anchor["study"])
    models = cmd.model or list(anchor["study"]["cohorts"]["fixed"]["models"])
    study = desktop.model_study(pilot, models)
    first, last = cmd.tasks
    require(1 <= first <= last <= len(study["tasks"]), "Invalid task range")
    entries = index(root, anchor)
    scope = {(i, m) for i in range(first, last + 1) for m in models}
    slots = len(scope) * 2 * len(desktop.SYSTEMS)
    budget = Decimal(study["cohorts"]["fixed"]["slot_budget_usd"])
    print(f"{slots} sessions including prior runs, nominal USD {slots * budget}. Last responses can exceed it.")
    pending = []
    results = []
    blocked = []
    for number in range(first, last + 1):
        task = study["tasks"][number - 1]
        if not all(task in desktop.native_controls.sources(p) for p in desktop.SYSTEMS):
            blocked.append(task)
            continue
        missing = []
        for model in models:
            folder = entries.get((number, model))
            if not folder:
                missing.append(model)
                continue
            cfg = load(folder / "native.json")
            require(cfg["study"]["providers"][model] == study["providers"][model], "Different provider")
            if (folder / "report-zh.md").is_file():
                results.extend(read_rows(folder, study, number, model))
                continue
            if getattr(cmd, "unix_only", False) and (folder / "linux/trials.json").is_file() and (folder / "mac/trials.json").is_file():
                continue
            registered = cfg["study"]["cohorts"]["fixed"]["models"]
            bounds = cfg["selection"]
            require(all((i, m) in scope for m in registered
                        for i in range(bounds["first"], bounds["last"] + 1)), "Pending directory exceeds scope")
            if folder not in [p[0] for p in pending]:
                pending.append((folder, None, None))
        if missing:
            folder = root / f"q{number}"
            if folder.exists():
                folder = root / f"q{number}-extra-{len(entries)}"
            pending.append((folder, number, missing))
    print(f"{len(results)}/{slots} completed. {len(pending)} pending directories. Missing controls: {blocked}")
    if cmd.action == "analyze":
        summarize(results)
        return
    if cmd.plan:
        return
    if not getattr(cmd, "skip_unsupported", False):
        require(not blocked, f"Unsupported native tasks: {blocked}")
    plat = "unix" if getattr(cmd, "unix_only", False) else "both"
    transient = ("connection is invalid", "utm got an error", "jsondecodeerror", "timeoutexpired", "timed out")
    for folder, number, missing in pending:
        print("Preparing" if cmd.prepare else "Running", folder, flush=True)
        for attempt in range(1, 4):
            try:
                desktop.execute(SimpleNamespace(directory=folder, source=source, builds=Path(anchor["builds"]),
                                                mac_base=anchor["mac_base"], windows_base=anchor["windows_base"],
                                                platform=plat, jobs=cmd.jobs, model=missing, prepare=cmd.prepare,
                                                tasks=(number, number) if number else None, probe=None, report=False,
                                                cleanup=False, smoke=False))
                break
            except Exception as err:
                msg = str(err)
                unsettled = list(folder.glob("*/model-*/runs/slot-*/pending.json")) if folder.exists() else []
                if attempt < 3 and not unsettled and any(tok in msg.lower() for tok in transient):
                    print(f"Transient error on {folder} (attempt {attempt}/3), retrying: {msg[:200]}", flush=True)
                    continue
                raise
        if not cmd.prepare:
            if plat == "unix":
                require((folder / "linux/trials.json").exists() and (folder / "mac/trials.json").exists(),
                        "Paused before the next range")
            else:
                require((folder / "report-zh.md").exists(), "Paused before the next range")
