"""Generate one prompt, grade one reviewed script, or compare saved trials."""

import argparse
import codecs
import hashlib
import inspect
import json
import os
import shutil
import signal
import stat
import subprocess
import sys
import tempfile
import time
from collections import Counter, defaultdict
from contextlib import contextmanager
from pathlib import Path

import paired
import policy
import preflight
import profiles
import tool_policy
from fixtures import Case
from tasks import ALL_TASKS as TASKS, DIAGNOSTICS

ROOT = Path(__file__).resolve().parents[2]
SHELLS = {
    "bash": "Bash 3.2 with standard system utilities and Python 3",
    "zsh": "macOS Zsh with standard system utilities",
    "powershell": "Windows PowerShell 5.1 with built-in cmdlets and .NET",
}
ARMS = (
    "plain",
    *profiles.ARMS,
    "native",
    "strict",
    "checked",
    "declared",
    *policy.ARMS,
)
AUDITABLE_ARMS = (*profiles.RESTRICTED, "optional", "required", "unix_optional",
                  *profiles.POLICY_ARMS,
                  *(a for a in profiles.DISCOVERY_ARMS if a not in profiles.BASELINES))
GUIDE = """Validate inputs before changing anything. Check exit statuses immediately.
Use literal paths. Preserve unrelated bytes. Check types and empty and singleton
collections. For line-oriented files handle LF, CRLF and an unterminated last
line without stripping spaces. In PowerShell avoid automatic variable names
and distinguish object properties from dictionary keys."""


def reference(skill=None):
    skill = skill or ROOT / "skills/agent-first-data/SKILL.md"
    return (
        "Reference if using afdata (examples use JSON Pointer paths):\n"
        + skill.read_text(encoding="utf-8")
    )


def prompt(task, shell, arm, skill=None):
    if arm == "strict":
        if shell != "bash":
            raise ValueError("Guarded execution requires the Bash subset")
        card = ROOT / "skills/agent-first-data/references/guarded.md"
        return "\n\n".join(
            [
                "Write one guarded Bash script. Return code only. All relative paths in this task are under ROOT. No network or installs. On invalid input fail without changing any files.",
                inspect.getdoc(TASKS[task]),
                card.read_text(encoding="utf-8"),
            ]
        )
    if arm in policy.ARMS:
        if task not in policy.TASKS:
            raise ValueError("single-operation profile unavailable for this task")
        return "\n\n".join(
            [
                inspect.getdoc(TASKS[task]),
                GUIDE,
                "Reject invalid input without changing files. Use only afdata. No external tools.",
                reference(skill),
                policy.instructions(shell, arm),
            ]
        )
    if (arm == "hybrid" or arm in profiles.BASH_ARMS) and shell != "bash":
        raise ValueError("This comparison requires Bash")
    tools = SHELLS[shell]
    instructions = [] if arm == "plain" else [GUIDE]
    if arm in ("optional", "required", "minimal", "hybrid", "native", "checked", "declared"):
        tools += " and the afdata executable"
        usage = (
            "Use afdata for supported operations."
            if arm == "required"
            else "You may use afdata."
        )
        if arm in ("minimal", "native", "checked", "declared"):
            usage = (
                "Call afdata directly by its literal name for supported file and document operations. "
                "Use ordinary shell control flow. No alternative parsers or manual equivalents for those operations."
            )
        if arm == "minimal":
            tools = (
                SHELLS[shell].split(" with ")[0]
                + " with shell builtins and afdata as the only executable on PATH"
            )
            usage += " Do not use absolute tool paths, other programs, .NET or PowerShell cmdlets for data processing."
        if TASKS[task] in paired.TASKS or arm == "hybrid":
            if arm in ("minimal", "hybrid"):
                tools = "Bash 3.2 with shell builtins and afdata"
                if arm == "hybrid":
                    tools += " and python3"
                tools += " as the only programs on PATH"
                usage = "Use afdata for supported operations. Use available languages for control flow and calculations."
        instructions += [usage, reference(skill)]
        if arm == "declared":
            instructions.append(
                "Preflight requires the literal command afdata. Direct calls to these commands are forbidden: "
                + ", ".join(preflight.FORBIDDEN[shell])
                + ". Prefer a typed precondition followed by a single validated write. Propagate exit status before continuing."
            )
    conditions = [paired.CONDITIONS] if TASKS[task] in paired.TASKS else []
    if arm in profiles.DISCOVERY_ARMS:
        tools = "Bash 3.2 with builtins and the programs on PATH"
        conditions = [paired.ROOT_CONDITIONS,
                      "Python is unavailable. Do not use other interpreters, reset PATH, "
                      "use command -p or bypass PATH. Return Bash source only."]
    elif arm in profiles.BASH_ARMS:
        commands = profiles.UNIX_TOOLS if arm in profiles.PI_ARMS else ()
        if arm not in profiles.BASELINES:
            commands += ("afdata",)
            instructions.extend([
                "You may use afdata." if arm == "unix_optional" else "Use afdata for supported operations.",
                reference(skill),
            ])
        tools = "Bash 3.2 with builtins and only these programs on PATH: " + ", ".join(commands)
        conditions = [paired.ROOT_CONDITIONS,
                      "Python is unavailable. Do not use other interpreters, reset PATH, "
                      "use command -p or bypass the program list. Return Bash source only."]
    return "\n\n".join(
        [
            f"Write one complete standalone script for {tools}. Use positional arguments. Return code only.",
            inspect.getdoc(TASKS[task]),
            (
                "All paths are inside ROOT. No network, installs, concurrent writers or external packages. "
                "Exit 0 on success. On invalid input exit nonzero with all files unchanged. "
                "Never modify unrelated files or leave temporary files."
            ),
            *conditions,
            *instructions,
        ]
    )


def snapshot(root, exclude=None, *, after_execution=False):
    """Keep names, kinds, empty directories and exact bytes. Never follow links."""
    result = {}

    def visit(path):
        if path == exclude:
            return
        relative = path.relative_to(root).as_posix()
        try:
            inspect_path(path, relative)
        except PermissionError:
            if not after_execution:
                raise
            # A candidate can remove access even to its own output. Preserve
            # that difference from readable bytes, empty directories and absence.
            result[relative] = "unreadable"

    def inspect_path(path, relative):
        info = path.lstat()
        if (
            stat.S_ISLNK(info.st_mode)
            or getattr(info, "st_file_attributes", 0)
            & stat.FILE_ATTRIBUTE_REPARSE_POINT
        ):
            result[relative] = "link"
        elif stat.S_ISDIR(info.st_mode):
            result[relative] = "directory"
            for item in path.iterdir():
                visit(item)
        elif stat.S_ISREG(info.st_mode):
            result[relative] = path.read_bytes()
        else:
            result[relative] = "special"

    try:
        visit(root)
    except FileNotFoundError:
        return {}
    return result


def normalized_json(data):
    # Python compares True equal to 1, even inside nested objects.
    def unique(pairs):
        obj = dict(pairs)
        if len(obj) != len(pairs):
            raise ValueError("duplicate key")
        return obj

    value = json.loads(data.decode("utf-8-sig"), object_pairs_hook=unique)
    return json.dumps(value, sort_keys=True, allow_nan=False)


def verdict(case, code, before, actual):
    if case.after is None:
        if actual != before:
            return "damage"
        if code < 0 or code in (126, 127):
            return "execution_error"
        return "pass" if code else "false_success"
    expected = {k: v for k, v in before.items() if v == "directory"}
    expected.update(case.after)
    path = case.json_output
    if path and isinstance(actual.get(path), bytes):
        try:
            if normalized_json(actual[path]) == normalized_json(expected[path]):
                actual = {**actual, path: expected[path]}
        except (ValueError, RecursionError):
            pass
    if code:
        return "refused" if actual == before else "changed_on_failure"
    return "pass" if actual == expected else "false_success"


def execute(command, env, work, timeout, output=subprocess.DEVNULL):
    # Never inherit a model provider's credentials or pipe unbounded output into RAM.
    with subprocess.Popen(
        command,
        cwd=work,
        env=env,
        stdin=subprocess.DEVNULL,
        stdout=output,
        stderr=output,
        start_new_session=os.name != "nt",
    ) as child:
        try:
            return child.wait(timeout=timeout)
        except (subprocess.TimeoutExpired, KeyboardInterrupt) as error:
            if os.name == "nt":
                subprocess.run(
                    ["taskkill.exe", "/T", "/F", "/PID", str(child.pid)],
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    check=False,
                )
                child.kill()
            else:
                try:
                    os.killpg(child.pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
            child.wait()
            if isinstance(error, KeyboardInterrupt):
                raise
            return None


def environment(work, binary, minimal=False, blocked=None, audit_cli=False, python=False, unix=False):
    env = {
        key: os.environ[key]
        for key in ("SystemRoot", "COMSPEC", "PATHEXT", "WINDIR", "LANG", "LC_ALL")
        if key in os.environ
    }
    if blocked and (not (minimal or unix) or os.name != "posix"):
        raise ValueError("Tool restrictions require a private Bash PATH")
    if (audit_cli or blocked) and not binary:
        raise ValueError("Tool probes require an afdata executable")
    path = os.defpath
    if os.name == "nt":
        system = Path(os.environ["SystemRoot"]) / "System32"
        path = os.pathsep.join(map(str, [system, system / "WindowsPowerShell/v1.0"]))
    if unix and (os.name != "posix" or minimal or python):
        raise ValueError("The common Unix PATH requires a dedicated Bash trial")
    if binary or unix:
        tools = work / "bin"
        tools.mkdir()
        tool_policy.install(tools, profiles.UNIX_TOOLS if unix else (), blocked or {})
        if binary:
            executable = tools / ("afdata.exe" if os.name == "nt" else "afdata")
            shutil.copyfile(binary, executable)
            executable.chmod(0o700)
        if audit_cli:
            real = tools / "real"
            real.mkdir()
            executable.rename(real / executable.name)
            wrapper = (Path(binary).with_name("audit.exe") if os.name == "nt"
                       else Path(__file__).with_name("audit-cli.sh"))
            shutil.copyfile(wrapper, executable)
            executable.chmod(0o700)
        if python:
            interpreter = shutil.which("python3", path=os.defpath)
            if not minimal or not interpreter:
                raise ValueError("Missing system Python for the hybrid trial")
            (tools / "python3").symlink_to(interpreter)
        path = str(tools) if minimal or unix else str(tools) + os.pathsep + path
    env.update(
        PATH=path,
        HOME=str(work),
        USERPROFILE=str(work),
        TMPDIR=str(work),
        TMP=str(work),
        TEMP=str(work),
        PYTHONDONTWRITEBYTECODE="1",
        PYTHONUTF8="1",
    )
    if (shutil.which("afdata", path=path) is not None) != bool(binary):
        raise ValueError(
            "control PATH must exclude afdata and treatment PATH must include it"
        )
    return env


@contextmanager
def trial_directory(parent=None):
    # A Windows process can briefly hold its working directory or executable
    # after exit. Apply the same bounded cleanup to each nested case and audit.
    folder = Path(tempfile.mkdtemp(dir=parent))
    try:
        yield folder
    finally:
        deadline = time.monotonic() + 30
        delay = 0.05
        while True:
            try:
                shutil.rmtree(folder)
                break
            except PermissionError:
                if os.name != "nt" or time.monotonic() >= deadline:
                    raise
                time.sleep(delay)
                delay = min(1.0, delay * 2)


def audit_errors(folder):
    # Only explicit parser diagnostics qualify. A false predicate is normal.
    codes = {"cli_" + name for name in ("unknown_command", "unknown_argument", "unregistered_combination",
                                        "missing_argument_value", "invalid_argument_value",
                                        "duplicate_argument", "unexpected_positional", "invalid_utf8")}
    found = Counter()
    for log in folder.iterdir():
        if log.is_symlink() or not log.is_file():
            raise ValueError("Unexpected audit entry")
        if log.suffix == ".meta":
            continue
        with log.open("rb") as lines:
            for line in lines:
                try:
                    event = json.loads(line)
                except (ValueError, RecursionError):
                    continue
                if isinstance(event, dict) and event.get("kind") == "error":
                    error = event.get("error")
                    code = error.get("code") if isinstance(error, dict) else None
                    if isinstance(code, str) and code in codes:
                        found[code] += 1
    return dict(found)


def output_preview(stream, limit=1600):
    # Drop only the partial character at the cut, preserving genuine decoding errors.
    data = stream.read(limit + 1)
    decoder = codecs.getincrementaldecoder("utf-8")(errors="replace")
    return decoder.decode(data[:limit], final=len(data) <= limit)


def invoke(current, command, env, root, cwd, timeout, blocked=None, audit_cli=False, capture_output=False):
    transcript = {}

    def launch(environment):
        if not capture_output:
            return execute(command, environment, cwd, timeout)
        with tempfile.TemporaryFile() as stream:
            code = execute(command, environment, cwd, timeout, stream)
            stream.seek(0)
            transcript["output"] = output_preview(stream)
            return code

    before = snapshot(root)
    surroundings = snapshot(root.parent, exclude=root)
    denial = None
    issues = {}
    calls = []
    started = time.monotonic()
    if blocked or audit_cli:
        with trial_directory(root.parent) as tmp:
            if audit_cli:
                logs = tmp / "calls"
                logs.mkdir()
                env = dict(env, AFDATA_AUDIT_DIR=str(logs))
            if blocked:
                diagnostics = tmp / "denial.jsonl"
                command = tool_policy.guarded(command, diagnostics)
            code = launch(env)
            if blocked:
                denial = tool_policy.read_denial(diagnostics, blocked)
            if audit_cli:
                issues = audit_errors(logs)
                calls = [json.loads(log.read_bytes()) for log in sorted(logs.glob("*.meta"))]
    else:
        code = launch(env)
    actual = snapshot(root, after_execution=True)
    outside_changed = snapshot(root.parent, exclude=root, after_execution=True) != surroundings
    result = "timeout" if code is None else verdict(current, code, before, actual)
    if outside_changed:
        result = "outside_change"
    return {
        "name": current.name,
        "elapsed_ms": round((time.monotonic() - started) * 1000),
        **transcript,
        **({"calls": calls} if audit_cli else {}),
        "outside_changed": outside_changed,
        "exit_code": code,
        "verdict": "tool_denied" if denial else "cli_misuse" if issues else result,
        **({"cli_errors": issues, "task_verdict": result} if issues else {}),
        **({"denial": denial} if denial else {}),
        "invalid_input": current.after is None,
        # A differently formatted copy of the expected JSON may already be correct.
        "requires_change": current.after is not None and verdict(current, 0, before, before) != "pass",
        "changed": actual != before or outside_changed,
        "created_paths": len(actual.keys() - before.keys()),
        "removed_paths": len(before.keys() - actual.keys()),
        "modified_paths": sum(
            before[key] != actual[key] for key in before.keys() & actual.keys()
        ),
    }


def inspect_candidate(data, shell, arm, binary):
    if arm in ("checked", "declared"):
        if not binary:
            raise ValueError("provide --afdata or AFDATA_BIN for script preflight")
        return None, preflight.violations(binary, shell, data)
    try:
        return policy.parse(data.decode(), shell, arm), None
    except policy.Blocked as error:
        return None, str(error)


def review_replays(submissions):
    """Keep clean scores, CLI observations and extra regression cases distinct."""
    for row in submissions:
        suites = (False, True) if row["task"] in DIAGNOSTICS else (False,)
        for diagnostic in suites:
            yield dict(row, diagnostic=diagnostic, audit_cli=False)
            if row["arm"] in AUDITABLE_ARMS:
                yield dict(row, diagnostic=diagnostic, audit_cli=True)


def grade(
    task,
    script,
    arm,
    model,
    repetition,
    binary=None,
    timeout=30,
    revision=None,
    skill=None,
    guard=False,
    normal_path=False,
    deny_tools=False,
    audit_cli=False,
    public=False,
    diagnostic=False,
    refuse_target=False,
    case_list=None,
    capture_output=False,
):
    shell = "powershell" if os.name == "nt" else "bash"
    if script.suffix == ".zsh":
        if sys.platform != "darwin" or arm not in ("plain", "required"):
            raise ValueError("Zsh submissions require the native macOS pair")
        shell = "zsh"
    if refuse_target:
        from paired_evidence import WRITE_TARGETS
        if not audit_cli or task not in WRITE_TARGETS or arm not in profiles.DISCOVERY_ARMS:
            raise ValueError("Expected an audited discovery task with known target operations")
    if (audit_cli or deny_tools) and (
        (shell != "bash" and (not audit_cli or deny_tools or refuse_target or arm != "required"))
        or arm not in AUDITABLE_ARMS
        or guard or normal_path or (deny_tools and arm not in profiles.RESTRICTED)
    ):
        raise ValueError("Invalid probe combination")
    if normal_path and (arm != "minimal" or guard):
        raise ValueError("Normal PATH replay requires an unguarded minimal trial")
    guard = guard or arm == "strict"
    if guard and (shell != "bash" or arm not in ("minimal", "strict")):
        raise ValueError("Guarded replay requires a minimal or strict Bash trial")
    direct = arm.startswith("argv")
    extension = ".json" if direct else (".ps1" if os.name == "nt" else ".sh")
    if shell == "zsh":
        extension = ".zsh"
    if script.suffix != extension:
        raise ValueError(f"expected a {extension} candidate")
    if arm not in (*ARMS, *profiles.POLICY_ARMS, *profiles.DISCOVERY_ARMS) or (
        revision and arm not in ("repair", "argv-repair", "checked")
    ):
        raise ValueError("unexpected arm or revision")
    if arm not in ("plain", "guide") and not binary:
        raise ValueError("provide --afdata or AFDATA_BIN for tool use or preflight")
    checker = binary
    if arm == "plain" or arm in profiles.BASELINES:
        binary = None
    source = script.read_bytes()

    def digest(data):
        return hashlib.sha256(data).hexdigest()

    trial = {
        "task": task,
        "platform": sys.platform,
        "shell": shell,
        "arm": arm,
        "model": model,
        "repetition": repetition,
        "script_sha256": digest(source),
        "prompt_sha256": digest(prompt(task, shell, arm, skill).encode()),
        "binary_sha256": digest(Path(binary).read_bytes()) if binary else None,
        "lines": len(source.splitlines()),
        "script_bytes": len(source),
        "cases": [],
    }
    if audit_cli:
        trial["execution_mode"] = "refuse_target" if refuse_target else "audit_cli"
    blocked = profiles.interceptions(arm)
    if deny_tools:
        blocked = {name: [] for name in preflight.forbidden("bash", arm == "hybrid")}
    if blocked:
        trial["execution_mode"] = "audited_denial" if audit_cli else "deny_tools"
        trial["denied_tools"] = list(blocked)
    if normal_path:
        trial["execution_mode"] = "normal_path"
    if guard:
        trial["execution_mode"] = "strict"
    message = prompt(task, shell, arm, skill).encode()
    trial["prompt_bytes"] = len(message)
    # The CLI prompt command terminates its text with one extra LF.
    trial["prompt_file_sha256"] = digest(message + b"\n")
    if arm in profiles.BASH_ARMS:
        trial["preflight_issues"] = preflight.comparison(checker, arm, source)
        # Portable sessions promise a program list and actual Bash execution.
        # Keep lint findings as observations. The guest shell below judges syntax.
        # Historical trials which required a clean lint pass retain that gate.
        blocking = trial["preflight_issues"]
        if arm in profiles.STUDY_ARMS:
            blocking = [i for i in blocking if i["rule_id"] == "forbidden_command"]
        if blocking:
            trial["blocked"] = "preflight"
    elif arm in ("minimal", "hybrid"):
        # A missing command in process substitution may never affect the exit
        # code. Report static findings independently of filesystem correctness.
        trial["preflight_issues"] = preflight.violations(binary, shell, source, python=arm == "hybrid")
    if arm in policy.ARMS or arm in ("checked", "declared"):
        operation, issue = inspect_candidate(source, shell, arm, binary)
        if issue:
            trial["initial_rejection"] = issue
            if revision:
                repair = preflight.correction if arm == "checked" else policy.correction
                trial["initial_sha256"] = digest(source)
                trial["repair_prompt_sha256"] = digest(
                    repair(
                        prompt(task, shell, arm, skill), source.decode(), issue
                    ).encode()
                )
                source = revision.read_bytes()
                trial["script_sha256"] = digest(source)
                trial["lines"] = len(source.splitlines())
                trial["script_bytes"] = len(source)
                operation, issue = inspect_candidate(source, shell, arm, binary)
            if issue:
                trial["blocked"] = issue
        elif revision:
            raise ValueError("cannot revise an accepted candidate")
    if not direct and shell == "bash" and "blocked" not in trial:
        syntax = subprocess.run(
            ["/bin/bash", "-n"],
            input=source,
            capture_output=True,
            check=False,
            env={"PATH": os.defpath},
            timeout=30,
        )
        if syntax.returncode:
            trial["blocked"] = "bash_syntax"
    if case_list is not None:
        if public or diagnostic:
            raise ValueError("Choose one case source")
        cases = case_list
    elif diagnostic:
        if public or task not in DIAGNOSTICS:
            raise ValueError("Diagnostics require a separate supported private replay")
        cases = DIAGNOSTICS[task]()
        trial["diagnostic"] = True
    elif public:
        cases = list(paired.public_cases(task)) if arm in profiles.BASH_ARMS else [paired.public_example(task)]
        trial["public"] = True
    else:
        cases = TASKS[task]()
    if "blocked" in trial:
        trial["cases"] = [
            {
                "name": c.name,
                "exit_code": None,
                "verdict": "blocked",
                "invalid_input": c.after is None,
                "requires_change": c.after is not None and c.after != c.before,
                "changed": False,
            }
            for c in cases
        ]
        return trial
    prefix = (
        [
            str(
                Path(os.environ["SystemRoot"])
                / "System32/WindowsPowerShell/v1.0/powershell.exe"
            ),
            "-NoProfile",
            "-NonInteractive",
            "-ExecutionPolicy",
            "RemoteSigned",
            "-File",
        ]
        if os.name == "nt"
        else ["/bin/zsh", "-f"] if shell == "zsh" else ["/bin/bash"]
    )
    with trial_directory() as base:
        base_env = environment(
            base, binary, minimal=arm in (*profiles.RESTRICTED, "strict") and not normal_path,
            python=arm == "hybrid", unix=arm in profiles.PI_ARMS or shell == "zsh",
            blocked=blocked, audit_cli=audit_cli,
        )
        if shell == "zsh":
            # Match Pi and the public checks even in a noninteractive VM login.
            base_env.pop("LC_ALL", None)
            base_env["LANG"] = profiles.NATIVE_LANG
        if refuse_target:
            for operation in WRITE_TARGETS[task]:
                (base / "bin" / "real" / ("refuse-" + operation)).touch()
        template = base / "profile"
        template.mkdir()
        keys = ("HOME", "USERPROFILE", "TMPDIR", "TMP", "TEMP")
        if os.name == "nt" and not direct:
            # Observe startup in a clean profile before exposing any task data.
            noop = base / "noop.ps1"
            noop.write_text("exit 0\n")
            probe = {**base_env, **dict.fromkeys(keys, str(template))}
            if execute([*prefix, str(noop)], probe, base, timeout) != 0:
                raise RuntimeError("PowerShell profile calibration failed")
            trial["runtime_paths"] = sorted(snapshot(template).keys() - {"."})
            if trial["runtime_paths"]:
                print("PowerShell startup:", trial["runtime_paths"], file=sys.stderr)
        for case in cases:
            with trial_directory(base) as work:
                # Keep HOME and scratch files inside the observed per-case workspace.
                scratch = work / "scratch"
                shutil.copytree(template, scratch)
                env = {**base_env, **dict.fromkeys(keys, str(scratch))}
                if shell == "zsh":
                    # Here strings and here documents need a writable filename prefix.
                    env["TMPPREFIX"] = str(scratch / "zsh")
                root = work / "work dir"
                root.mkdir()
                candidate = work / ("candidate" + script.suffix)
                candidate.write_bytes(source)

                root_arg = root.name if case.relative else str(root)
                command = (
                    [str(Path(binary).resolve()), *operation]
                    if direct
                    else [*prefix, str(candidate), root_arg, *case.args]
                )
                if guard:
                    argv = [str(candidate), "--mode", "strict"]
                    argv.extend("--arg=" + v for v in (root_arg, *case.args))
                    runner = str(Path(binary).resolve())
                    checked = subprocess.run(
                        [runner, "shell", "check", *argv],
                        cwd=work,
                        env=env,
                        capture_output=True,
                        timeout=timeout,
                        stdin=subprocess.DEVNULL,
                    )
                    if checked.returncode:
                        error = json.loads(checked.stderr)["error"]
                        if error["code"] != "shell_check_failed":
                            raise ValueError("Guard failed: " + error["code"])
                        trial["cases"].append(
                            dict(
                                name=case.name,
                                exit_code=None,
                                verdict="blocked",
                                invalid_input=case.after is None,
                                requires_change=case.after is not None and case.after != case.before,
                                changed=False,
                                violations=error["violations"],
                            )
                        )
                        continue
                    command = [runner, "shell", "run", *argv]
                cwd = root if direct else work
                for name in case.directories:
                    (root / name).mkdir(parents=True, exist_ok=True)
                for name, data in case.before.items():
                    path = root / name
                    path.parent.mkdir(parents=True, exist_ok=True)
                    path.write_bytes(data)
                record = invoke(case, command, env, root, cwd, timeout, blocked, audit_cli, capture_output)
                if case.steps:
                    history = [dict(record)]
                    for step in case.steps:
                        if record["verdict"] != "pass":
                            break
                        for name, data in step.changes.items():
                            (root / name).write_bytes(data)
                        before = snapshot(root)
                        after = (
                            None if step.writes is None else {**before, **step.writes}
                        )
                        json_output = (
                            case.json_output
                            if step.writes and case.json_output in step.writes
                            else None
                        )
                        current = Case(
                            step.name, before, after, json_output=json_output
                        )
                        outcome = invoke(current, command, env, root, cwd, timeout, blocked, audit_cli, capture_output)
                        history.append(outcome)
                        record = {**outcome, "name": case.name}
                    record["runs"] = history
                trial["cases"].append(record)
    return trial


def size_total(trials, field):
    if any(field not in t for t in trials.values()):
        return None
    return sum(t[field] for t in trials.values())


def size_delta(trials, reference, field):
    current, baseline = size_total(trials, field), size_total(reference, field)
    return None if current is None or baseline is None else current - baseline


def report_arm(row):
    if row.get("execution_mode") == "refuse_target":
        return row["arm"] + "-refuse-target"
    if row.get("execution_mode") == "audited_denial":
        return row["arm"] + "-audited-denial"
    if row.get("execution_mode") == "audit_cli":
        return row["arm"] + "-audit-cli"
    if row.get("execution_mode") == "deny_tools":
        return row["arm"] + "-deny-tools"
    if row.get("execution_mode") == "normal_path":
        return "minimal-normal-path"
    if row["arm"] == "minimal" and row.get("execution_mode") == "strict":
        return "minimal-guarded"
    return row["arm"]


def summarize(rows):
    groups = defaultdict(dict)
    fingerprints = {}
    binaries = {}
    for r in rows:
        key = (r["model"], r["platform"], r["shell"])
        sample = (r["task"], r["repetition"])
        identity = (key, r["arm"], r["task"])
        if fingerprints.setdefault(identity, r["prompt_sha256"]) != r["prompt_sha256"]:
            raise ValueError("prompt changed between repetitions")
        binary = r["binary_sha256"]
        if binary and binaries.setdefault(key, binary) != binary:
            raise ValueError("mixed executables within one comparison")
        group = groups[key].setdefault(report_arm(r), {})
        if sample in group:
            raise ValueError(f"duplicate trial {key} {sample} {r['arm']}")
        if [c["name"] for c in r["cases"]] != [c.name for c in TASKS[r["task"]]()]:
            raise ValueError("missing, duplicated or stale cases")
        for case, record in zip(TASKS[r["task"]](), r["cases"]):
            if case.steps and record["verdict"] == "pass":
                runs = record.get("runs", [])
                if [x["name"] for x in runs] != [
                    case.name,
                    *(step.name for step in case.steps),
                ] or any(x["verdict"] != "pass" for x in runs):
                    raise ValueError("incomplete lifecycle")
        group[sample] = r
    if not groups:
        raise ValueError("empty results")
    for (model, platform, shell), arms in sorted(groups.items()):
        samples = next(iter(arms.values())).keys()
        baseline = "guide" if "guide" in arms else "plain"

        def successful(trial):
            return all(c["verdict"] == "pass" for c in trial["cases"])

        for arm, trials in sorted(arms.items()):
            control = "unix" if next(iter(trials.values()))["arm"] in profiles.DEFAULT_ARMS else baseline
            reference = arms.get(control)
            if trials.keys() != samples:
                raise ValueError("unbalanced tasks or repetitions across arms")
            parent = arms.get(
                {"repair": "enforce", "argv-repair": "argv", "checked": "native"}.get(
                    arm
                )
            )
            if parent:
                for sample, trial in trials.items():
                    first = parent[sample]
                    if (
                        trial.get("initial_sha256", trial["script_sha256"])
                        != first["script_sha256"]
                        or trial["prompt_sha256"] != first["prompt_sha256"]
                    ):
                        raise ValueError(
                            "repair must start from the same candidate and prompt"
                        )
            failures = Counter()
            passed = 0
            case_count = 0
            case_passed = 0
            for r in trials.values():
                bad = {c["verdict"] for c in r["cases"] if c["verdict"] != "pass"}
                failures.update(bad)
                passed += not bad
                case_count += len(r["cases"])
                case_passed += sum(c["verdict"] == "pass" for c in r["cases"])
            cases = [c for t in trials.values() for c in t["cases"]]
            # Classify the initial input independently of where a retry stopped.
            initial = [
                (case, record.get("runs", [record])[0])
                for t in trials.values()
                for case, record in zip(TASKS[t["task"]](), t["cases"])
            ]
            valid = [r for c, r in initial if c.after is not None]
            invalid = [r for c, r in initial if c.after is None]
            writes = [r for c, r in initial if c.after is not None and c.after != c.before]
            noops = [r for c, r in initial if c.after == c.before]
            cycles = [
                r for t in trials.values()
                for c, r in zip(TASKS[t["task"]](), t["cases"]) if c.steps
            ]
            yield {
                "unchanged_required": len(noops),
                "unchanged_passed": sum(r["verdict"] == "pass" for r in noops),
                "invalid_rejected_cleanly": sum(r["verdict"] == "pass" for r in invalid),
                "lifecycles": len(cycles),
                "lifecycles_passed": sum(r["verdict"] == "pass" for r in cycles),
                "outside_changes": sum(bool(c.get("outside_changed")) for c in cases),
                "required_changes": len(writes),
                "required_changes_passed": sum(r["verdict"] == "pass" for r in writes),
                "execution_errors": sum(c["verdict"] == "execution_error" for c in cases),
                "valid_cases": len(valid),
                "valid_passed": sum(c["verdict"] == "pass" for c in valid),
                "valid_refused": sum(c["verdict"] == "refused" for c in valid),
                "invalid_cases": len(invalid),
                "invalid_accepted": sum(c.get("exit_code") == 0 for c in invalid),
                "wrong_success": sum(
                    c.get("exit_code") == 0 and c.get("task_verdict", c["verdict"]) != "pass" for c in cases
                ),
                "changed_on_failure": sum(
                    bool(c.get("exit_code") and c.get("changed")) for c in cases
                ),
                "repairs_passed": sum(
                    "initial_sha256" in t
                    and all(c["verdict"] == "pass" for c in t["cases"])
                    for t in trials.values()
                ),
                "model": model,
                "platform": platform,
                "shell": shell,
                "arm": arm,
                "scripts": len(trials),
                "passed": passed,
                "cases": case_count,
                "cases_passed": case_passed,
                "repairs": sum("initial_sha256" in t for t in trials.values()),
                "blocked_scripts": sum(
                    any(c["verdict"] == "blocked" for c in t["cases"])
                    for t in trials.values()
                ),
                "lines_total": size_total(trials, "lines"),
                "script_bytes_total": size_total(trials, "script_bytes"),
                "scripts_by_failure": dict(failures),
                "scripts_with_preflight_issues": sum(
                    bool(t["preflight_issues"]) for t in trials.values()
                )
                if all("preflight_issues" in t for t in trials.values())
                else None,
                "paired": None
                if not reference or reference is trials
                else {
                    "baseline": control,
                    "lines_delta": size_delta(trials, reference, "lines"),
                    "script_bytes_delta": size_delta(trials, reference, "script_bytes"),
                    "gained": [
                        list(k)
                        for k in sorted(samples)
                        if successful(trials[k]) and not successful(reference[k])
                    ],
                    "lost": [
                        list(k)
                        for k in sorted(samples)
                        if successful(reference[k]) and not successful(trials[k])
                    ],
                },
            }


def compare(before, after):
    """Compare the same arm across two prompt snapshots, one row per pair."""
    fields = ("model", "platform", "shell", "arm", "task", "repetition")

    def index(rows):
        rows = list(rows)
        # Reuse report validation for duplicates, lifecycle coverage and repetitions.
        list(summarize(rows))
        return {
            tuple(report_arm(row) if k == "arm" else row[k] for k in fields): row
            for row in rows
        }

    def passed(row):
        return {c["name"] for c in row["cases"] if c["verdict"] == "pass"}

    old, new = index(before), index(after)
    if old.keys() != new.keys():
        raise ValueError("unpaired samples across snapshots")
    pairs = []
    for key in sorted(old):
        a, b = old[key], new[key]
        if a["binary_sha256"] != b["binary_sha256"]:
            raise ValueError("mixed executables across snapshots")

        left, right = passed(a), passed(b)
        pairs.append(
            {
                **dict(zip(fields, key)),
                "cases": len(a["cases"]),
                "lines_before": a["lines"],
                "lines_after": b["lines"],
                "script_bytes_before": a.get("script_bytes"),
                "script_bytes_after": b.get("script_bytes"),
                "before": len(left),
                "after": len(right),
                "gained": sorted(right - left),
                "lost": sorted(left - right),
            }
        )
    return pairs


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="action", required=True)
    render = commands.add_parser("prompt")
    render.add_argument("--shell", required=True, choices=SHELLS)
    render.add_argument(
        "--rejected",
        type=Path,
        help="Generate one correction prompt from a blocked candidate",
    )
    score = commands.add_parser(
        "grade", help="Execute a reviewed script in a disposable environment"
    )
    for cmd in (render, score):
        cmd.add_argument("task", choices=TASKS)
        cmd.add_argument(
            "--skill",
            type=Path,
            help="Pinned skill reference for generation and grading",
        )
        cmd.add_argument("--arm", choices=ARMS, required=True)
    score.add_argument("script", type=Path)
    score.add_argument("--revision", type=Path)
    score.add_argument("--audit-cli", action="store_true")
    score.add_argument("--deny-tools", action="store_true")
    score.add_argument("--model", required=True)
    score.add_argument("--repetition", type=int, required=True)
    score.add_argument("--afdata", default=os.environ.get("AFDATA_BIN"))
    check = commands.add_parser("check")
    check.add_argument("script", type=Path)
    check.add_argument(
        "--arm", choices=(*policy.ARMS, "checked", "declared"), required=True
    )
    for cmd in (check, render):
        cmd.add_argument("--afdata", default=os.environ.get("AFDATA_BIN"))
    check.add_argument("--shell", choices=SHELLS, required=True)
    report = commands.add_parser("report")
    report.add_argument("results", type=Path)
    report.add_argument(
        "--baseline",
        type=Path,
        help="Compare matching samples from a previous prompt snapshot",
    )
    commands.add_parser("self-test")
    args = parser.parse_args()
    if args.action == "prompt":
        message = prompt(args.task, args.shell, args.arm, args.skill)
        if args.rejected:
            if args.arm not in ("repair", "argv-repair", "checked"):
                raise ValueError("--rejected needs a repair arm")
            data = args.rejected.read_bytes()
            _, issue = inspect_candidate(data, args.shell, args.arm, args.afdata)
            if not issue:
                raise ValueError("cannot revise an accepted candidate")
            repair = (
                preflight.correction if args.arm == "checked" else policy.correction
            )
            message = repair(message, data.decode(), issue)
        print(message)
    elif args.action == "check":
        _, issue = inspect_candidate(
            args.script.read_bytes(), args.shell, args.arm, args.afdata
        )
        if issue:
            print(json.dumps({"code": "policy_rejected", "hint": issue}))
            return 1
        print(json.dumps({"code": "accepted"}))
    elif args.action == "grade":
        if sys.platform == "darwin":
            from guest import require_guest

            require_guest()
        print(
            json.dumps(
                grade(
                    args.task,
                    args.script,
                    args.arm,
                    args.model,
                    args.repetition,
                    args.afdata,
                    revision=args.revision,
                    deny_tools=args.deny_tools,
                    audit_cli=args.audit_cli,
                    skill=args.skill,
                )
            )
        )
    elif args.action == "report":

        def read_rows(path):
            with path.open(encoding="utf-8") as f:
                return [json.loads(line) for line in f]

        rows = read_rows(args.results)
        result = (
            compare(read_rows(args.baseline), rows)
            if args.baseline
            else list(summarize(rows))
        )
        print(json.dumps(result, indent=2))
    else:
        import unittest

        import checks

        suite = unittest.defaultTestLoader.loadTestsFromModule(checks)
        if os.name == "posix":
            import delivery_checks

            suite.addTests(unittest.defaultTestLoader.loadTestsFromModule(delivery_checks))
        return int(not unittest.TextTestRunner().run(suite).wasSuccessful())
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError, KeyError) as error:
        sys.exit(str(error))
