"""Paired native Pi sessions in isolated Linux, macOS and Windows guests."""

from contextlib import ExitStack
import base64
from io import BytesIO
import json
import os
import shutil
from pathlib import Path
import subprocess
import tempfile
import time
from types import SimpleNamespace
import uuid
import zipfile

from desktop_vm import (MAC_ROOT, WIN_ROOT, cleanup, launchers, mac_agent, mac_pool, prepare_windows, runtime,
                        tart_exec, windows_agent)
import exercises
import native_controls
import native_pi
from paired_evidence import native_write_targets
import profiles
import robust
import robust_cases
from robust_results import load, records, require
from runner_billing import Ledger, preflight
import runner_smoke
import tart_vm
import utm_guest
import windows_bench

HERE = Path(__file__).resolve().parent
SYSTEMS = ("linux", "mac", "windows")
BUILDS = ("afdata-linux", "afdata-mac", "afdata.exe", "audit.exe", "python.zip")


def selection(study, bounds):
    first, last = bounds
    require(1 <= first <= last <= len(study["tasks"]), "Invalid native task range")
    tasks = study["tasks"][first - 1:last]
    for name in SYSTEMS:
        missing = set(tasks) - native_controls.sources(name).keys()
        require(not missing, f"Missing {name} references for {sorted(missing)}")
    return dict(first=first, last=last, tasks=tasks)


def skill_manifest(folder):
    require((folder / "SKILL.md").is_file() and not folder.is_symlink(), "Missing local Skill")
    files = {}
    for path in folder.rglob("*"):
        require(not path.is_symlink(), "Unexpected Skill link")
        if path.is_file():
            files["skills/agent-first-data/" + path.relative_to(folder).as_posix()] = robust.sha(path.read_bytes())
    return files


def model_study(study, models):
    """Keep pilot routes authoritative and use registered routes for additional models."""
    registry = HERE.parent / "portable/agent-cost"
    labels = {k: v for cohort in load(registry / "study.json")["cohorts"].values()
              for k, v in cohort["models"].items()}
    fixed = study["cohorts"]["fixed"]
    labels.update(fixed["models"])
    providers = {**load(registry / "providers.json"), **study["providers"]}
    require(models and len(set(models)) == len(models) and all(m in labels and m in providers for m in models),
            "Select distinct registered models")
    return dict(study, providers={m: providers[m] for m in models},
                cohorts=dict(fixed=dict(fixed, models={m: labels[m] for m in models})))


def configure(cmd):
    root = cmd.directory.resolve()
    marker = root / "native.json"
    requested = getattr(cmd, "probe", None)
    bounds = getattr(cmd, "tasks", None)
    assets = getattr(cmd, "builds", None)
    models = getattr(cmd, "model", None)
    probe = None
    if requested:
        require(cmd.platform in ("mac", "windows"), "Select one --platform for --probe")
        probe = dict(platform=cmd.platform, model=requested[0], task=requested[1])
    snapshot = root / "skills/agent-first-data"
    if not marker.exists():
        require(cmd.source and (cmd.windows_base or cmd.platform == "mac"),
                "Provide --source and a stopped --windows-base for Windows")
        require(not set(root.iterdir()) - {root / "controller.lock"}, "Choose an unused native directory")
        source = cmd.source.resolve()
        require(load(source / "scope.json")["tasks"] >= 3, "Expected the completed pilot")
        run = load(source / "run.json")
        require(not run["smoke"], "Synthetic source")
        study = run["study"]
        config = dict(source=str(source), windows_base=cmd.windows_base, mac_base=cmd.mac_base or "afdata-macos",
                      study=study)
        if models:
            require(bounds and assets, "Selecting models requires --tasks and --builds")
            config.update(pilot_study=study, study=model_study(study, models))
        if assets:
            require(bounds, "Different builds need a separate task range")
            config.update(builds=str(assets.resolve()), asset_hashes={
                k: robust.sha((assets / k).read_bytes()) for k in BUILDS})
        if bounds:
            require(cmd.platform in ("both", "unix") and not probe, "A task range runs on all three platforms")
            config["selection"] = selection(study, bounds)
        if probe:
            require(probe["task"] in study["tasks"][:3] and probe["model"] in study["cohorts"]["fixed"]["models"],
                    "Select a model and task from the pilot")
        if probe or bounds:
            local = HERE.parents[2] / "skills/agent-first-data"
            require(local.resolve() not in root.parents and root != local.resolve(), "Run outside the Skill")
            if probe:
                config.update(probe=probe, probe_skill=skill_manifest(local))
            else:
                config["skill_manifest"] = skill_manifest(local)
            shutil.copytree(local, snapshot, symlinks=True)
        robust.save(marker, config)
    config = load(marker)
    require(not models or sorted(config["study"]["cohorts"]["fixed"]["models"]) == sorted(models), "Changed model list")
    require(not assets or str(assets.resolve()) == config.get("builds"), "Changed builds directory")
    if bounds:
        require(config.get("selection") == selection(config["study"], bounds), "Changed task range")
    if "selection" in config:
        scope = config["selection"]
        require(cmd.platform in ("both", "unix") and selection(config["study"], (scope["first"], scope["last"])) == scope,
                "Changed native selection")
        if not cmd.cleanup:
            require(skill_manifest(snapshot) == config["skill_manifest"], "Changed frozen Skill")
    require(not probe or config.get("probe") == probe, "Changed probe scope")
    if config.get("probe"):
        require(cmd.platform in ("both", config["probe"]["platform"]), "Changed probe platform")
        cmd.platform = config["probe"]["platform"]
        if not cmd.cleanup and not cmd.report:
            require(skill_manifest(snapshot) == config["probe_skill"], "Changed probe Skill")
    source = Path(config["source"])
    require(not cmd.source or source == cmd.source.resolve(), "Changed source")
    require(not cmd.mac_base or cmd.mac_base == config["mac_base"], "Changed macOS base")
    if cmd.windows_base and not config["windows_base"]:
        config["windows_base"] = cmd.windows_base
        robust.save(marker, config)
    require(not cmd.windows_base or config["windows_base"] == cmd.windows_base, "Changed Windows base")
    require(cmd.platform == "mac" or cmd.cleanup or config["windows_base"], "Supply --windows-base")
    data = load(source / "config.json")
    controls = Path(data["controls"])
    win = source / "supplements/3/windows"
    if not (win / "model-1/runs/plan.json").exists() or (root / "windows/assets").exists():
        win = root / "windows/assets"
    binaries = controls
    if "builds" in config:
        binaries = win = Path(config["builds"])
        if not cmd.cleanup:
            for name in BUILDS:
                require(robust.sha((binaries / name).read_bytes()) == config["asset_hashes"][name],
                        "Changed native build " + name)
    cfg = SimpleNamespace(root=root, sdk=Path(data["sdk"]), skill=controls / "agent-first-data",
                          key=Path(data["key_file"]), windows=win, mac=binaries / "afdata-mac",
                          linux=binaries / "afdata-linux", **config)
    if config.get("probe") or config.get("selection"):
        cfg.skill = snapshot
    cfg.journal = root / "windows/clones"
    cfg.pkg = cfg.sdk / "node_modules/@earendil-works/pi-coding-agent"
    cfg.version = load(cfg.pkg / "package.json")["version"]
    cfg.platforms = ("mac", "windows") if cmd.platform == "both" else (cmd.platform,)
    if "selection" in config:
        cfg.platforms = ("linux", "mac") if cmd.platform == "unix" else SYSTEMS
        run = load(source / "run.json")
        require(not run["smoke"] and run["study"] == getattr(cfg, "pilot_study", cfg.study), "Changed source study")
        if hasattr(cfg, "pilot_study"):
            selected = list(cfg.study["cohorts"]["fixed"]["models"])
            require(model_study(cfg.pilot_study, selected) == cfg.study, "Changed registered model or route")
        cfg.runtime = run["runtime"]
        cfg.archive = source / "pi.tar"
        if not cmd.cleanup and not cmd.report:
            require(os.environ.get("CONTAINER_BIN") == cfg.runtime, "Expected original Linux container runtime")
            require(robust.sha(cfg.archive.read_bytes()) == run["archive_sha256"], "Changed Linux Pi bundle")
    return cfg


def execute(cmd):
    from runner import exclusive
    with ExitStack() as locks:
        with exclusive(cmd.directory.resolve()):
            cfg = configure(cmd)
            for name in (("windows",) if cmd.cleanup else cfg.platforms):
                locks.enter_context(exclusive(cfg.root / name))
        operate(cfg, cmd)


def operate(cfg, cmd):
    if not (cmd.cleanup or cmd.report or cmd.prepare or cmd.smoke):
        for name in cfg.platforms:
            (cfg.root / name / "pause").unlink(missing_ok=True)
    import ssh_guest
    if not ssh_guest.target() and not cmd.report and ("windows" in cfg.platforms or cmd.cleanup) and any(cfg.journal.glob("*.json")):
        protected = {utm_guest.identify(cfg.windows_base)}
        if (cfg.root / "staging.json").exists():
            protected.add(load(cfg.root / "staging.json")["vm"])
        utm_guest.recover(cfg.journal, protected)
    if cmd.cleanup:
        return cleanup(cfg)
    if hasattr(cfg, "selection") and not cmd.report:
        prepare_selection(cfg, cmd)
        if cmd.prepare:
            return
    if cmd.prepare:
        for platform in cfg.platforms:
            runtime(cfg, platform)
        if "windows" in cfg.platforms:
            prepare_windows(cfg)
        return
    run(cfg, cmd)


class NativeTarget:
    def __init__(self, cfg, platform):
        self.platform = platform
        self.win = platform == "windows"
        self.root = WIN_ROOT if self.win else MAC_ROOT + "/" + uuid.uuid4().hex
        self.card = self.root + "/home/.pi/agent/skills/agent-first-data/SKILL.md"
        self.tool = "powershell" if self.win else "bash"
        self.filename = "solution.ps1" if self.win else "solution.zsh"
        self.binary = cfg.windows / "afdata.exe" if self.win else cfg.mac
        self.shell = "Windows PowerShell 5.1" if self.win else "macOS Zsh"
        self.invocation = ("powershell.exe -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File solution.ps1"
                           if self.win else "/bin/zsh -f solution.zsh")
        self.availability = ("This is a native Windows VM. Use the powershell tool for real Windows PowerShell 5.1 commands. "
                             "Built-in cmdlets and .NET are available." if self.win else
                             "This is a native macOS VM. The tool named bash actually runs /bin/zsh. Use Zsh syntax. "
                             "Use shell builtins and the supplied macOS utilities on PATH: " + ", ".join(profiles.UNIX_TOOLS))
        self.required = ("The CLI afdata is installed on PATH in this VM and in the grader. "
                         + native_pi.required_guidance(self.filename, self.shell))
        self.review_vm = None

    def prompt(self, task):
        import inspect
        import run
        question = inspect.getdoc(robust_cases.TASKS[task])
        if self.win and task == "list_notes":
            question = question.replace("Names can include\nquotes, backslashes, tabs and line feeds but no other control characters.",
                                        "Names can include literal Windows filename metacharacters.")
        if self.win:
            question = question.replace("Argument ROOT ($1).", "Argument ROOT.")
        return "\n\n".join([
            f"Write one complete standalone {self.shell} script using positional arguments.",
            question,
            "All paths are inside ROOT. No network, installs, concurrent writers, additional interpreters or "
            "external packages. Exit 0 on success. On invalid input exit nonzero with all files unchanged. "
            "Never modify unrelated files or leave temporary files.",
            "ROOT can be an absolute or relative directory path containing spaces. Inputs are regular files and "
            "directories, without links or duplicate JSON keys. Do not change PATH or bypass the tool list.",
            run.GUIDE, exercises.input_rules(task),
            f"Work autonomously here. Save {self.filename} in the workspace as UTF-8. "
            + ("A UTF-8 BOM is supplied at submission. For arbitrary positional strings, including leading dashes, "
               "read $args without a param block. " if self.win else "")
            + f"Create and run your own tests in this native VM before submitting. Run {self.invocation} ROOT [ARGS...] "
            "from outside ROOT with empty stdin. Inspect actual output and errors. Fix problems yourself. "
            "Only this file is submitted by your final message. If public checks fail you can repair while "
            "the budget lasts. Hidden tests never give feedback. Do not hardcode examples. Keep your final message short."])

    def config(self, args, row):
        flags = list(native_pi.FLAGS)
        flags[flags.index("--tools") + 1] = "read," + self.tool + ",edit,write"
        guidance = self.availability
        if row["condition"] == "required":
            guidance += "\n\n" + self.required
        return dict(filename=self.filename, model=args.model, maxOutput=args.limits["max_output_tokens"],
                    lang=profiles.NATIVE_LANG,
                    utilities=list(profiles.UNIX_TOOLS) if not self.win else [],
                    args=[*flags, "--model", args.model, "--append-system-prompt", guidance])


def smoke_provider(args, row):
    target = args.target
    source = ("Write-Output 'ok'\nexit 0\n" if target.win else "print -r -- ok\nexit 0\n")
    bad = ("Write-Error 'probe_failure'\nexit 9\n" if target.win else "print -u2 -- probe_failure\nexit 9\n")
    command = ("$PSVersionTable.PSVersion.ToString(); " if target.win else "print -r -- $ZSH_VERSION; ")
    if not target.win:
        command += f"if [[ -r {MAC_ROOT}/runtime/bin/afdata ]]; then print exposed; exit 12; fi; "
    command += target.invocation
    steps = []
    if not target.win:
        steps.append((target.tool, dict(command=r"cat <<<'literal input' && printf '%b\n' '\u4e2d'"),
                      ("literal input", "中")))
    if target.win:
        steps.append((target.tool, dict(command="Write-Output '中文标记' < $null"),
                      ("中文标记", "ParserError", ":2 ", "21", "Command exited with code 1")))
    if row["condition"] == "required":
        steps += [("read", dict(path=target.card), ()), (target.tool, dict(command="afdata --version"), ())]
        if target.win:
            pipe = """$v = '{"key":"中文输入"}' | afdata read - /key --to text --raw
if ($LASTEXITCODE -ne 0 -or $v -cne '中文输入') { exit 3 }
Write-Output $v"""
            steps.append((target.tool, dict(command=pipe), ("中文输入",)))
            replacement = """$p = Join-Path $PWD 'empty replacement.txt'
[IO.File]::WriteAllText($p, 'a-b')
try {
    $old = '-'
    afdata text replace $p "--old=$old" --new=
    if ($LASTEXITCODE -ne 0 -or [IO.File]::ReadAllText($p) -cne 'ab') { exit 4 }
    $json = afdata file list --raw $PWD --suffix .txt --relative
    if ($LASTEXITCODE -ne 0) { exit 5 }
    $items = ConvertFrom-Json -InputObject $json
    if ($items.Count -ne 1 -or $items[0] -isnot [string] -or $items[0] -cne 'empty replacement.txt') { exit 6 }
} finally { [IO.File]::Delete($p) }
Write-Output 'replacement and array passed'"""
            steps.append((target.tool, dict(command=replacement), ("replacement and array passed",)))
    steps += [("write", dict(path=target.filename, content=bad), ()),
              (target.tool, dict(command=command), ("probe_failure",)),
              ("write", dict(path=target.filename, content=source), ()),
              (target.tool, dict(command=command), ("ok",)), (None, {}, ())]
    expected = ()

    def respond(payload):
        nonlocal expected
        require(steps, "Extra smoke request")
        if expected:
            last = payload["messages"][-1]
            output = str(last["content"])
            require(last["role"] == "tool" and all(token in output for token in expected)
                    and "\ufffd" not in output, f"Native Pi did not receive {expected}")
        op, arguments, expected = steps.pop(0)
        identity = "smoke-" + uuid.uuid4().hex
        robust.save(args.runs / "receipts" / (robust.sha(identity.encode()) + ".json"),
                    dict(provider_name="offline", native_tokens_prompt=1000, native_tokens_completion=100,
                         native_tokens_reasoning=0, total_cost=0.001, is_byok=False))
        return runner_smoke.reply(payload, len(steps), op, arguments, identity)
    return respond


def session(args, row, folder, gateway):
    if not args.target.win:
        args = SimpleNamespace(**dict(vars(args), target=NativeTarget(args.cfg, "mac")))
        gateway.args = args
    target = args.target
    task = row["task"]
    required = row["condition"] == "required"
    arm = "portable_afdata" if required else "portable_unix"
    path = folder / target.filename
    log = folder.with_suffix(".log")
    prompt = target.prompt(task)
    require(robust.sha(prompt.encode()) == row["prompt_sha256"], "Task changed")
    (folder / "prompt.txt").write_text(prompt, encoding="utf8")
    info = dict(row, model=args.model, **args.limits, max_repairs=None, reviews=[], upstream=args.upstream,
                binary_sha256=robust.sha(target.binary.read_bytes()) if required else None)
    native_pi.append(log, dict(pi=args.cfg.version, model=args.model, shell=target.shell))
    observe = native_pi.record_tools(folder, arm, log, card=target.card, platform=target.platform)
    agent = windows_agent if target.win else mac_agent
    with agent(args, row, folder) as bridge:
        ready = bridge.receive(time.monotonic() + 60)["ready"]
        require(ready["arch"] == "arm64" and ready["os"] == ("win32" if target.win else "darwin")
                and (ready["version"].startswith("5.1.") if target.win else ready["shell"] == "/bin/zsh"
                     and ready["version"]), "Wrong runtime")
        info["runtime"] = ready
        native_pi.append(log, dict(runtime=ready))
        started = time.monotonic()
        deadline = started + args.limits["timeout_seconds"]
        bridge.send(prompt=prompt)
        outcome = "budget"
        source = b""
        while time.monotonic() < deadline:
            try:
                msg = bridge.receive(deadline)
            except TimeoutError:
                break
            for event in msg["events"]:
                observe(event)
            source = base64.b64decode(msg["source"], validate=True)
            if source:
                source.decode("utf-8-sig")
                if target.win:
                    source = windows_bench.PowerShell.encode(source)
                path.write_bytes(source)
            else:
                path.unlink(missing_ok=True)
            if "completion" in msg:
                wire = gateway.respond(msg["completion"])
                if wire is None:
                    break
                bridge.send(data=wire)
                continue
            if msg["stderr"]:
                with (folder / "pi.stderr").open("a", encoding="utf8") as stderr:
                    print(msg["stderr"], file=stderr)
            if msg.get("stop") == "length":
                outcome = "length"
                break
            require(msg["exit"] == 0 and msg.get("stop") == "stop", "Native Pi failed: " + msg["stderr"][-500:])
            answer = (folder / "answer.txt").read_text(encoding="utf8")
            if args.smoke:
                require(source, "Missing smoke script")
                failure, calls, reason = None, [], None
                if not target.win and required:
                    reference = native_controls.sources("mac")[task]
                    error, ops, _ = mac_review(bridge.vm, task, True, reference.encode(), "")
                    require(not error and ops, "Failed Zsh public reference: " + str(error))
            elif target.win:
                failure, calls, reason = target.review_vm.review(args, task, arm, source, answer)
            else:
                failure, calls, reason = mac_review(bridge.vm, task, required, source, answer)
            n = len(info["reviews"])
            review = dict(number=n, passed=failure is None, sha256=robust.sha(source), bytes=len(source),
                          operations=calls, exception=reason)
            info["reviews"].append(review)
            native_pi.append(log, dict(submission=n, passed=review["passed"]))
            (folder / f"draft-{n}{path.suffix}").write_bytes(source)
            if failure is None:
                outcome = "submitted"
                break
            bridge.send(prompt=f"Public check after submission {n} failed. Repair {path.name} and test again.\n{failure}")
        if source:
            info.update(script_sha256=robust.sha(source), script_bytes=len(source), lines=len(source.splitlines()))
        info.update(outcome=outcome, seconds=round(time.monotonic() - started, 2), spend=gateway.status())
        robust.save(folder / "session.json", info)
        bridge.send()
    gateway.reconcile()


def target_for(cfg, platform):
    if platform == "linux":
        return native_pi.Bash(SimpleNamespace(linux=cfg.linux, platforms=("linux",),
                                             slot_budget_usd=cfg.study["cohorts"]["fixed"]["slot_budget_usd"]))
    return NativeTarget(cfg, platform)


def arguments(cfg, platform, smoke=False):
    target = target_for(cfg, platform)
    group = cfg.study["cohorts"]["fixed"]
    slots = list(robust.plan(cfg.study["tasks"], ["plain", "required"]))
    scope = getattr(cfg, "selection", None)
    slots = slots[(scope["first"] - 1) * 2:scope["last"] * 2] if scope else slots[:6]
    probe = getattr(cfg, "probe", None)
    if probe:
        require(probe["platform"] == platform and probe["model"] in group["models"], "Wrong probe target")
        slots = [r for r in slots if r["task"] == probe["task"] and r["condition"] == "required"]
        require(len(slots) == 1, "Expected a single tool session")
    for row in slots:
        row["prompt_sha256"] = robust.sha(target.prompt(row["task"]).encode())
    work = cfg.root / platform
    if smoke:
        work = work / "smoke" / uuid.uuid4().hex
    for i, (model, label) in enumerate(group["models"].items(), 1):
        if probe and model != probe["model"]:
            continue
        runs = work / f"model-{i}" / "runs"
        runs.mkdir(parents=True, exist_ok=True)
        args = SimpleNamespace(cfg=cfg, target=target, model=model, upstream=cfg.study["providers"][model],
                               label=f"{platform} {label}", skill=cfg.skill, slot_budget_usd=group["slot_budget_usd"],
                               slots=slots, limits=robust.DEFAULT_LIMITS, smoke=smoke, runs=runs)
        if platform == "linux":
            args.runtime, args.linux, args.archive = cfg.runtime, cfg.linux, cfg.archive
            args.calibration = dict(pi=cfg.version)
        else:
            args.session, args.fixture = session, smoke_provider
        yield args


def smoke_inputs(platform):
    sources = ([HERE / "native_guest.py", HERE / "runner_smoke.py"] if platform == "linux"
               else list(launchers(platform == "windows").values()))
    sources.extend([Path(__file__), HERE / "native_pi.py"])
    if platform == "mac":
        sources.extend([HERE.parent / "profiles.py", HERE / "visible.py"])
    return {p.name: robust.sha(p.read_bytes()) for p in sources}


def smoke(cfg, platform):
    import runner
    args = next(arguments(cfg, platform, smoke=True))
    args.ledger = Ledger(args, None, "offline")
    required = next(r for r in args.slots if r["condition"] == "required")
    if platform == "linux":
        args.reference = native_controls.sources(platform)[required["task"]].encode()
    if platform == "mac":
        from concurrent.futures import ThreadPoolExecutor
        with mac_pool(cfg), ThreadPoolExecutor(max_workers=2) as pool:
            list(pool.map(lambda row: runner.sample(args, row), args.slots[:2]))
    else:
        runner.sample(args, required)
    record = robust.completed_session(runner.slot_folder(args, required))
    require(record["outcome"] == "submitted", "Offline smoke failed")
    robust.save(cfg.root / platform / "smoke.json", dict(record, inputs=smoke_inputs(platform)))


def allocation(platforms, jobs):
    """Share a single concurrency limit. Queue whole platforms if jobs is smaller."""
    quotient, remainder = divmod(jobs, len(platforms))
    return [max(1, quotient + int(i >= len(platforms) - remainder)) for i in range(len(platforms))]


def run(cfg, cmd):
    from concurrent.futures import ThreadPoolExecutor
    import signal
    if cmd.report:
        return report(cfg)
    stops = [cfg.root / name / "pause" for name in cfg.platforms]
    def pause(*_):
        for path in stops:
            path.touch()

    cfg.pause = pause
    for sig in (signal.SIGINT, signal.SIGTERM):
        signal.signal(sig, pause)
    def parallel(action):
        def guarded(name, jobs):
            if not cmd.smoke and any(s.exists() for s in stops):
                return
            try:
                action(name, jobs)
            except BaseException:
                if not cmd.smoke:
                    pause()
                raise

        with ThreadPoolExecutor(max_workers=min(cmd.jobs, len(cfg.platforms))) as pool:
            runs = [pool.submit(guarded, name, jobs)
                    for name, jobs in zip(cfg.platforms, allocation(cfg.platforms, cmd.jobs))]
            for result in runs:
                result.result()

    if hasattr(cfg, "selection"):
        # No paid dispatch until every environment and endpoint has passed.
        def check(name, jobs):
            proof = cfg.root / name / "smoke.json"
            if not cmd.smoke and ((cfg.root / name / "trials.json").exists()
                                  or (proof.exists() and load(proof).get("inputs") == smoke_inputs(name))):
                return
            if name == "windows":
                cfg.staged = prepare_windows(cfg)
            smoke(cfg, name)

        parallel(check)
        if cmd.smoke or any(s.exists() for s in stops):
            return
        cfg.registered = {}
        for name in cfg.platforms:
            models = list(arguments(cfg, name))
            for args in models:
                if any(s.exists() for s in stops):
                    return
                authorize(args, cfg.key)
            cfg.registered[name] = models
    parallel(lambda name, jobs: platform_run(cfg, cmd, name, jobs))
    if not cmd.smoke and not any(s.exists() for s in stops):
        if not hasattr(cfg, "selection") or set(cfg.platforms) == set(SYSTEMS):
            report(cfg)
        else:
            print("Completed platforms", cfg.platforms, "in", cfg.root, "(remaining platforms pending)", flush=True)


def mac_review(vm, task, required, source, answer):
    from operation_audit import successful
    if not source:
        return "Save a complete UTF-8 solution.zsh under 65536 bytes.", [], None
    folder = MAC_ROOT + "/check-" + uuid.uuid4().hex
    data = BytesIO()
    with zipfile.ZipFile(data, "w") as archive:
        archive.write(HERE / "visible.py", "visible.py")
        archive.writestr("solution.zsh", source)
        archive.writestr("public.json", json.dumps(exercises.public_payload(task)))
        if required:
            archive.write(HERE.parent / "audit-cli.sh", "bin/afdata")
    script = f"""set -eu
mkdir -m 700 {folder}
cd {folder}
cat > data.zip
mkdir bin audit
/usr/bin/tar xf data.zip
for program in {' '.join(profiles.UNIX_TOOLS)}; do
    ln -s "$(which "$program")" bin/$program
done
"""
    if required:
        script += f"mkdir bin/real; cp {MAC_ROOT}/runtime/bin/afdata bin/real/afdata; chmod +x bin/afdata\n"
    script += f"""export HOME=$PWD TMPDIR=$PWD PYTHONUTF8=1 LANG={profiles.NATIVE_LANG}
{tart_vm.SANDBOX} /usr/bin/python3 -I -B visible.py --zsh < public.json"""
    result = json.loads(tart_exec(vm, "/bin/sh", "-c", script, data=data.getvalue()).stdout)
    calls = successful(result["calls"])
    reason = native_pi.exception_reason(answer) if required and not calls else None
    failure = None
    if result["failures"]:
        failure = ("Fresh public examples follow. Null writes means rejection without changes. "
                   "An empty writes object means success without changes. "
                   "The repeat uses the same directory as the first call.\n" + json.dumps(result["failures"])[:3200])
    if required and not calls and not reason:
        failure = ((failure or "") + "\nNo successful afdata data operation was observed in public checks. "
                   "Use it for a required operation or explain in afdata_unavailable as instructed.")
    return failure, calls, reason


def unix_batch(cfg, items, label, platform):
    import sys
    import runner
    mac = platform == "mac"
    work = cfg.root / platform
    work.mkdir(exist_ok=True)
    log = work / (label + ".jsonl")
    with tempfile.TemporaryDirectory(dir=work) as temp:
        manifest = Path(temp) / "reviewed.json"
        rows = []
        for index, item in enumerate(items):
            path = manifest.parent / (str(index) + (".zsh" if mac else ".sh"))
            path.write_bytes(item["script"].encode())
            arm = item["arm"] if mac else dict(plain="portable_unix", required="portable_afdata")[item["arm"]]
            rows.append(dict(task=item["task"], slot=item["slot"], model=item["model"], arm=arm,
                             audit_cli=item["audit"], robust=True, with_keys=True,
                             repetition=1, script=path.name))
        robust.save(manifest, rows)
        if mac:
            with log.open("wb") as out:
                subprocess.run([sys.executable, "-I", "-B", HERE.parent / "tart_vm.py", "--base", cfg.mac_base,
                                "--afdata", cfg.mac, "--skill", cfg.skill / "SKILL.md", "--reviewed", manifest],
                               stdout=out, check=True)
        else:
            runner.grade_linux(cfg, manifest, log)
    trials = list(records(log))
    require(len(rows) == len(trials), "Incomplete Unix results")
    for row, trial, item in zip(rows, trials, items):
        require(all(trial[k] == row[k] for k in ("task", "slot", "model", "arm"))
                and trial["platform"] == ("darwin" if mac else "linux") and trial["shell"] == ("zsh" if mac else "bash")
                and (trial.get("execution_mode") == "audit_cli") == row["audit_cli"], "Wrong Unix result")
        if not mac:
            trial.update(arm=item["arm"], grader_arm=row["arm"])
    return trials


def mac_batch(cfg, items, label):
    return unix_batch(cfg, items, label, "mac")


def mac_refs():
    import robust_review
    return [dict(task=task, script=source.decode(), slot=i, model="control", arm="required", audit=audit)
            for i, task, _, _, source in robust_review.controls() if task in windows_bench.REFERENCES
            for audit in (False, True)]


def verify_mac(trials, binary):
    from robust_results import check_cases, slim_record
    refs = mac_refs()
    require(len(trials) == len(refs) == 2 * len(windows_bench.REFERENCES), "Incomplete macOS controls")
    for item, trial in zip(refs, trials):
        expected = dict(task=item["task"], script_sha256=robust.sha(item["script"].encode()))
        record = slim_record(trial)
        require(trial["model"] == "control" and trial["arm"] == "required" and trial["platform"] == "darwin"
                and trial["shell"] == "zsh" and check_cases(record, expected, binary), (item["task"], record["errors"][:2]))
        require((trial.get("execution_mode") == "audit_cli") == item["audit"]
                and (not item["audit"] or windows_bench.operations(trial)), "Missing audit")


def mac_controls(cfg):
    path = cfg.root / "mac/controls.json"
    if not path.exists():
        trials = mac_batch(cfg, mac_refs(), "controls")
        verify_mac(trials, robust.sha(cfg.mac.read_bytes()))
        robust.save(path, dict(platform=trials[0]["guest_os"], trials=trials))
        print("Zsh controls passed", sum(len(t["cases"]) for t in trials), "cases", flush=True)
    else:
        verify_mac(load(path)["trials"], robust.sha(cfg.mac.read_bytes()))


def calibrate_selection(cfg, platform, jobs):
    path = cfg.root / platform / "controls.json"
    tasks = cfg.selection["tasks"]
    binary = robust.sha(target_for(cfg, platform).binary.read_bytes())
    if path.exists():
        native_controls.verify(load(path)["trials"], binary, tasks, platform)
        return
    items = native_controls.items(tasks, platform)
    if platform == "windows":
        with windows_bench.grader(cfg.windows_base, cfg.windows, cfg.skill / "SKILL.md",
                                  journal=cfg.journal) as guest:
            version = guest.platform
            public = [dict(i, public=True, trace=True) for i in items]
            public_trials = guest.batch(public, jobs)
            robust.save(path.with_name("reference-public.json"), public_trials)
            failures = [(t["task"], t.get("execution_mode"), [(c["name"], c["verdict"], c.get("output", "")[:300])
                         for c in t["cases"] if c["verdict"] != "pass"]) for t in public_trials
                        if any(c["verdict"] != "pass" for c in t["cases"])
                        or (t.get("execution_mode") and not windows_bench.operations(t))]
            require(not failures, ("Windows reference errors", failures))
            print(platform, "public controls passed", len(public), flush=True)
            trials = native_controls.windows_replay(guest, path.parent, items, binary, jobs)
    else:
        trials = unix_batch(cfg, items, "controls", platform)
        version = trials[0]["guest_os"]
    native_controls.verify(trials, binary, tasks, platform)
    robust.save(path, dict(platform=version, trials=trials))
    path.with_name("reference-progress.json").unlink(missing_ok=True)
    print(platform, "reference and audit passed", sum(len(t["cases"]) for t in trials), "cases", flush=True)


def prepare_selection(cfg, cmd):
    from concurrent.futures import ThreadPoolExecutor, as_completed
    for name in cfg.platforms:
        if name != "linux":
            runtime(cfg, name)
        for args in arguments(cfg, name):
            freeze(args)
    # The Windows grader and the stopped Pi template are independent clones.
    # Stage Pi during offline calibration to avoid a second long transfer delay.
    stage = cmd.smoke and not (cfg.root / "staging.json").exists()
    workers = min(cmd.jobs, len(cfg.platforms) + int(stage))
    with ThreadPoolExecutor(max_workers=workers) as pool:
        jobs = min(6, max(1, cmd.jobs - len(cfg.platforms) + 1))
        futures = {pool.submit(calibrate_selection, cfg, p, jobs): p for p in cfg.platforms}
        if stage:
            futures[pool.submit(prepare_windows, cfg)] = "Windows Pi"
        errors = []
        for job in as_completed(futures):
            if job.exception():
                errors.append(job.exception())
                print(futures[job], "calibration failed", job.exception(), flush=True)
        if errors:
            raise errors[0]
    print("Verified native plans and controls", cfg.selection["tasks"], flush=True)


def freeze(args):
    cfg = args.cfg
    target = args.target
    path = args.runs / "plan.json"
    # With explicit builds and models the pilot supplies the Pi environment only.
    independent = hasattr(cfg, "pilot_study")
    origin = "model-1" if independent else args.runs.parent.name
    frozen = load(Path(cfg.source) / origin / "runs/plan.json")
    files = skill_manifest(cfg.skill)
    require(getattr(cfg, "skill_manifest", getattr(cfg, "probe_skill", frozen["skill"])) == files
            and (independent or frozen["model"] == args.model),
            "Skill or model changed")
    if target.platform == "linux":
        if not hasattr(cfg, "builds"):
            require(frozen["binaries"]["linux"] == robust.sha(target.binary.read_bytes()), "Changed Linux binary")
        require(frozen["calibration"]["pi"] == cfg.version, "Changed Linux Pi")
        inputs = [target.binary, cfg.archive, HERE / "visible.py", HERE.parent / "audit-cli.sh"]
        tools = native_pi.FLAGS
    else:
        inputs = [target.binary, cfg.root / (target.platform + "-runtime.zip"), *launchers(target.win).values()]
        inputs += ([cfg.windows / "audit.exe", cfg.windows / "python.zip", HERE / "windows_worker.py",
                    HERE.parent / "run.py"] if target.win
                   else [HERE / "visible.py", HERE.parent / "audit-cli.sh"])
        tools = target.config(args, args.slots[0])["args"]
    plan = dict(model=args.model, provider=args.upstream, slots=args.slots, limits=args.limits, pi=cfg.version,
                slot_budget_usd=args.slot_budget_usd, skill=files, shell=target.shell,
                tools=tools, required=target.required,
                availability=target.availability, public_error_lines=True,
                public={r["task"]: robust.sha(json.dumps(exercises.public_payload(r["task"]), sort_keys=True).encode())
                        for r in args.slots}, binaries={p.name: robust.sha(p.read_bytes()) for p in inputs})
    if hasattr(cfg, "selection"):
        plan.update(selection=cfg.selection, platform=target.platform,
                    write_targets=native_write_targets(cfg.selection["tasks"]),
                    graders={p.name: robust.sha(p.read_bytes()) for p in HERE.parent.glob("*.py")})
        if target.platform == "linux":
            plan.update(runtime=cfg.runtime, guidance=target.guidance,
                        image=os.environ.get("AFDATA_RUST_IMAGE", "rust:1.100.1-trixie"))
    if path.exists():
        require(load(path) == plan, "Native configuration changed")
    else:
        require(not list(args.runs.glob("slot-*")), "Missing native plan")
        robust.save(path, plan)


def probe_control(cfg, target):
    """Replay reviewed code separately from Pi sessions, without any inference."""
    from robust_results import check_cases, slim_record
    task = cfg.probe["task"]
    if target.win:
        source = windows_bench.REFERENCES[task]
        items = [dict(task=task, script=source, slot=0, model="control", arm="required",
                      public=False, audit=audit) for audit in (False, True)]
        with windows_bench.grader(cfg.windows_base, cfg.windows, cfg.skill / "SKILL.md",
                                  journal=cfg.journal) as guest:
            windows_controls(cfg, guest)
            trials = guest.batch(items, 2)
        data = source.encode("utf-8-sig")
    else:
        items = [r for r in mac_refs() if r["task"] == task]
        trials = mac_batch(cfg, items, "probe-control")
        data = items[0]["script"].encode()
    expected = dict(task=task, script_sha256=robust.sha(data))
    binary = robust.sha(target.binary.read_bytes())
    trial, audit = trials
    for result, mode in ((trial, None), (audit, "audit_cli")):
        require(result["model"] == "control" and result.get("execution_mode") == mode
                and check_cases(slim_record(result), expected, binary), "Reference verification failed")
    operations = sorted(set(windows_bench.operations(audit)))
    require(operations, "No audited reference operation")
    robust.save(cfg.root / target.platform / "probe-control.json", dict(trials=trials, operations=operations))
    print("Offline reference", task, len(trial["cases"]), "cases passed, operations", operations, flush=True)


def windows_controls(cfg, guest):
    if hasattr(cfg, "selection"):
        expected = load(cfg.root / "windows/controls.json")["platform"]
        if os.environ.get("AFDATA_WINDOWS_SSH"):
            require(guest.platform["CLI"] == expected["CLI"]
                    and guest.platform["Python"] == expected["Python"], "Changed Windows grader")
        else:
            require(guest.platform == expected, "Changed Windows grader")
        return
    calibration = load(cfg.windows / "controls.json")
    windows_bench.verify_controls(calibration["trials"], robust.sha((cfg.windows / "afdata.exe").read_bytes()))
    require(guest.platform == calibration["platform"], "Changed Windows platform")
    robust.save(cfg.root / "windows/controls.json", calibration)


def authorize(args, key):
    import runner
    active = any(not runner.completed(runner.slot_folder(args, r)) for r in args.slots)
    provider = (preflight(args, key) if active else load(args.runs / "endpoint.json")["provider_name"])
    args.ledger = Ledger(args, key, provider)


def windows_batches(guest, items, work, jobs):
    """Resume private grading at a verified trial boundary, independent of job count."""
    path = work / "private-progress.json"
    trials = load(path) if path.exists() else []
    require(len(trials) <= len(items), "Unexpected Windows replay count")
    for result, item in zip(trials, items):
        windows_bench.check_trial(result, item)
    while len(trials) < len(items):
        batch = items[len(trials):len(trials) + 2 * jobs]
        try:
            trials.extend(guest.batch(batch, jobs))
        except ValueError as err:
            if "JSONDecodeError" in str(err):
                print("Retrying Windows private batch one trial at a time after audit glitch", flush=True)
                for one in batch:
                    for retry in range(3):
                        try:
                            print("  retrying trial", one["task"], one["slot"], one["arm"], "audit=", one["audit"], "try=", retry + 1, flush=True)
                            trials.extend(guest.batch([one], 1))
                            robust.save(path, trials)
                            break
                        except ValueError as inner:
                            if retry < 2 and "JSONDecodeError" in str(inner):
                                continue
                            raise
            else:
                raise
        robust.save(path, trials)
        print("Windows private checks", len(trials), "/", len(items), flush=True)
        if (work / "pause").exists():
            return None
    return trials


def platform_run(cfg, cmd, name, jobs):
    import runner
    work = cfg.root / name
    stop = work / "pause"
    out = work / "trials.json"
    win = name == "windows"
    if out.exists() and not cmd.smoke:
        if win:
            cleanup(cfg)
        return
    if hasattr(cfg, "registered"):
        models = cfg.registered[name]
    else:
        runtime(cfg, name)
        models = list(arguments(cfg, name))
    active = [a for a in models if any(not runner.completed(runner.slot_folder(a, r)) for r in a.slots)]
    # Validate the frozen scope, credentials and ledger before staging Pi.
    # Offline checks never need an inference key.
    if not cmd.smoke and not hasattr(cfg, "registered"):
        for args in models:
            freeze(args)
            authorize(args, cfg.key)
    if name == "mac" and not hasattr(cfg, "selection"):
        mac_controls(cfg)
    proof = work / "smoke.json"
    needs_smoke = cmd.smoke or not proof.exists() or load(proof).get("inputs") != smoke_inputs(name)
    if win and (active or needs_smoke):
        cfg.staged = prepare_windows(cfg)
    if needs_smoke:
        smoke(cfg, name)
    if cmd.smoke and getattr(cfg, "probe", None) and not stop.exists():
        probe_control(cfg, models[0].target)
    if cmd.smoke or stop.exists():
        return
    card = cfg.skill / "SKILL.md"
    groups = 1 if getattr(cfg, "probe", None) else len(models[0].slots) // 2
    def sample():
        runner.schedule(active, 0, groups, jobs, stop.exists, on_failure=cfg.pause)

    if active and win:
        with windows_bench.grader(cfg.windows_base, cfg.windows, card, journal=cfg.journal) as guest:
            windows_controls(cfg, guest)
            for args in active:
                args.target.review_vm = windows_bench.PowerShell(cfg.windows, guest)
            sample()
    elif active and name == "mac":
        with mac_pool(cfg):
            sample()
    elif active:
        sample()
    if stop.exists():
        print(name, "paused", flush=True)
        return
    items = list(windows_bench.submissions(models))
    print(name, "private checks", len(items), "trials", flush=True)
    if win:
        with windows_bench.grader(cfg.windows_base, cfg.windows, card, journal=cfg.journal) as guest:
            windows_controls(cfg, guest)
            trials = windows_batches(guest, items, work, min(jobs, 6))
    else:
        trials = unix_batch(cfg, items, "private", name)
    if trials is None:
        return
    robust.save(out, trials)
    if win:
        (work / "private-progress.json").unlink(missing_ok=True)
        cleanup(cfg)


def evidence(folder, plan, info):
    runtime_info = info["runtime"]
    win = runtime_info["os"] == "win32"
    shell = "powershell" if win else "bash"
    required = info["condition"] == "required"
    arm = "portable_afdata" if required else "portable_unix"
    interpreters = {"linux": ("Linux Bash", "/bin/bash"), "darwin": ("macOS Zsh", "/bin/zsh"),
                    "win32": ("Windows PowerShell 5.1", utm_guest.POWERSHELL)}
    require(interpreters.get(runtime_info["os"]) == (plan["shell"], runtime_info["shell"])
            and (runtime_info["arch"] == "arm64" or (runtime_info["os"] == "linux" and runtime_info["arch"] == "x64"))
            and runtime_info["version"] and (not win or runtime_info["version"].startswith("5.1.")),
            "Wrong native interpreter")
    system = (folder / "system.txt").read_text(encoding="utf8")
    require(plan["availability"] in system and (plan["required"] in system) == required
            and (required or "afdata" not in system.lower()), "Wrong treatment in Pi system prompt")
    calls = [e for e in records(folder / (arm + ".jsonl")) if e["request"]["op"] == shell]
    return dict(native_os=runtime_info["os"], interpreter=runtime_info["shell"], version=runtime_info["version"],
                shell_calls=len(calls), pi=plan["pi"], node=runtime_info["node"])


def comparison_line(shell, model, rows):
    from supplement import comparisons
    pairs, _, _ = comparisons(rows, "passed")
    groups = [[s for s in rows if s["condition"] == arm] for arm in ("plain", "required")]
    counts = [f"{sum(s['passed'] for s in group)}/{len(group)}" for group in groups]
    totals = [sum(s["total_usd"] for s in group) for group in groups]
    costs = [sum(pair[arm]["total_usd"] for pair in pairs) for arm in (False, True)]
    change = f"{costs[1] / costs[0] - 1:+.1%}" if costs[0] else "—"
    list_only = sum(s.get("listing_only", 0) for s in groups[1])
    return (f"| {shell} | {model} | {counts[0]} | {counts[1]} | "
            f"{sum(s['used'] for s in groups[1])}/{len(groups[1])} | {list_only} | "
            f"{totals[0]:.6f} | {totals[1]:.6f} | {len(pairs)} | {change} |")


def probe_report(cfg, target, sessions):
    import supplement
    probe = cfg.probe
    require(len(sessions) == 1, "Expected exactly one probe result")
    row, = sessions
    require(row["condition"] == "required" and row["model"] == probe["model"]
            and row["task"] == probe["task"] and target.platform == probe["platform"], "Wrong probe result")
    group = cfg.study["cohorts"]["fixed"]
    operations = supplement.operation_label(row)
    lines = ["# afdata 原生单会话诊断", "",
             f"{group['models'][row['model']]} · {target.shell} · {row['task']} · Pi {cfg.version}", "",
             "只测必须使用组，采用工作区 Skill 快照。没有同期对照，不计算节省率。", "",
             "| 正式交付 | 严格通过 | 读取 Skill | 已执行操作 | 脚本行数 | 回复 | 输出 token | 耗时（秒） |",
             "|---:|---:|---:|---|---:|---:|---:|---:|",
             f"| {row['delivered']} | {row['passed']} | {row['read_skill']} | {operations} | "
             f"{row['lines'] or 0} | {row['requests']} | {row['output_tokens']} | {row['seconds']} |", "",
             f"每会话停止线 ${group['slot_budget_usd']}，按回复结算，最后一条可能越线。"
             f"实扣 ${row['openrouter_usd']:.6f}，BYOK 估算 ${row['byok_estimate_usd']:.6f}。", "",
             f"审计记录成功调用的操作，结果如何使用需复核脚本。[逐题数据]({target.platform}.csv)"]
    path = cfg.root / (target.platform + "-zh.md")
    path.write_text("\n".join(lines) + "\n", encoding="utf8")
    print(path, flush=True)


def report(cfg):
    import supplement
    summary = ["| 平台 | 模型 | 对照通过 | 工具通过 | 实际使用 | 其中仅列路径 | 对照总费用 | 工具总费用 | 共同通过 | 配对费用变化 |",
               "|---|---|---:|---:|---:|---:|---:|---:|---:|---:|"]
    results = []
    scope = getattr(cfg, "selection", None)
    tasks = scope["tasks"] if scope else cfg.study["tasks"][:3]
    title = f"第 {scope['first']}–{scope['last']} 题" if scope else "三题复测"
    lines = ["# afdata 原生脚本 " + title, "",
             f"Pi {cfg.version} 在每个目标系统内直接编辑、执行和调试，模型请求和计费由宿主转发。"
             "每个模型、平台、题目和条件各一次。两组使用相同题面，工具组要求先阅读 Skill，"
             "在可用时用 afdata 完成实际数据操作。", "",
             "每会话预算为 $" + cfg.study["cohorts"]["fixed"]["slot_budget_usd"] +
             "。按回复检查费用，最后一条回复可能越线。美元费用合计平台实扣和 BYOK 上游估算。",
             "", "严格通过要求预算内正式交付，且独立判题中全部用例通过。工具使用以另一次审计回放中成功的操作为准，"
             f"帮助和版本查询不计入。每组 {len(tasks)} 题，结果只适用于本次样本。", ""]
    if scope:
        lines += ["题目依冻结顺序为 " + "、".join(tasks) + "。按平台和模型分别配对，旧成绩未合并。"
                  "本轮同时提供工具、Skill 和使用要求，不能估计自然采用率。仅列路径也可能符合任务要求。", ""]
        if "list_notes" in tasks:
            lines += ["Windows 文件名不允许双引号、反斜杠及控制字符。list_notes 的特殊文件名用例"
                      "在两组都改用 Windows 合法的特殊字符。用例数相同，跨平台输入有差异。", ""]
    for name in cfg.platforms:
        work = cfg.root / name
        win = name == "windows"
        target = target_for(cfg, name)
        digest = robust.sha(target.binary.read_bytes())
        control = load(work / "controls.json")
        if scope:
            native_controls.verify(control["trials"], digest, tasks, name)
        else:
            (windows_bench.verify_controls if win else verify_mac)(control["trials"], digest)
        platform, shell = {"linux": ("linux", "bash"), "mac": ("darwin", "zsh"),
                           "windows": ("win32", "powershell")}[name]
        sessions = windows_bench.paired_summary(work, name, platform, shell, target.filename,
                                               target.binary.name, digest, evidence=evidence)
        if getattr(cfg, "probe", None):
            return probe_report(cfg, target, sessions)
        results.extend(sessions)
        os_version = control["platform"]["OS"] if win else control["platform"]
        versions = "、".join(sorted({s["version"] for s in sessions}))
        count = sum(bool(s["shell_calls"]) for s in sessions)
        plain, required = ([r for r in sessions if r["condition"] == arm] for arm in ("plain", "required"))
        lines += ["## " + target.shell, "",
                  f"系统版本 {os_version}，解释器版本 {versions}。{count}/{len(sessions)} 个会话调用了本机命令工具。"
                  "调用数包含探索和自测，未用于评分。", "",
                  f"对照组严格通过 {sum(s['passed'] for s in plain)}/{len(plain)}，"
                  f"必须使用组严格通过 {sum(s['passed'] for s in required)}/{len(required)}，"
                  f"实际执行数据操作 {sum(s['used'] for s in required)}/{len(required)}。"
                  f"[逐题 CSV]({name}.csv)", ""]
        for model, label in cfg.study["cohorts"]["fixed"]["models"].items():
            rows = [s for s in sessions if s["model"] == model]
            require(len(rows) == len(tasks) * 2 and {r["task"] for r in rows} == set(tasks), "Incomplete native pairs")
            summary.append(comparison_line(target.shell, label, rows))
            lines += supplement.shell_section(rows, label, "PowerShell" if win else shell.capitalize())
    summary += ["", "总费用包含全部会话。配对费用只比较同平台同模型两组都严格通过的题，负值表示使用工具后费用下降。",
                "", f"共 {len(results)} 个会话，正式交付 {sum(r['delivered'] for r in results)} 份。"
                f"核对 {sum(r['requests'] for r in results)} 张回执，平台实扣 "
                f"${sum(r['openrouter_usd'] for r in results):.6f}，BYOK 上游估算 "
                f"${sum(r['byok_estimate_usd'] for r in results):.6f}。", ""]
    lines[2:2] = summary
    label = "report-zh" if len(cfg.platforms) > 1 else cfg.platforms[0] + "-zh"
    path = cfg.root / (label + ".md")
    path.write_text("\n".join(lines), encoding="utf8")
    print(path, flush=True)


def status(root):
    """An in-progress snapshot uses only atomic session and plan files."""
    total = done = delivered = 0
    for name in SYSTEMS:
        work = root / name
        plans = sorted(work.glob("model-*/runs/plan.json"))
        if not plans:
            continue
        checks = [label for filename, label in (("controls.json", "references"), ("smoke.json", "Pi"))
                  if (work / filename).is_file()]
        print(name, "offline checks:", ", ".join(checks) or "pending")
        for file in plans:
            plan = load(file)
            finished, submitted, pending = 0, 0, 0
            for row in plan["slots"]:
                folder = file.parent / f"slot-{row['slot']:03d}"
                if (folder / "session.json").is_file():
                    info = robust.completed_session(folder)
                    submitted += info["outcome"] == "submitted"
                    finished += 1
                pending += (folder / "pending.json").is_file()
            from runner_report import spend
            total += len(plan["slots"])
            done += finished
            delivered += submitted
            paid, byok, missing, provisional, _ = spend(file.parent)
            print(name, plan["model"], f"{finished}/{len(plan['slots'])} finished, {submitted} submitted,",
                  pending, "pending,", missing, "missing receipts,",
                  f"debit ${paid:.6f}, BYOK ${byok:.6f}, provisional ${provisional:.6f},",
                  "graded" if (work / "trials.json").is_file() else "not graded")
    print(f"Total {done}/{total} finished, {delivered} submitted")
