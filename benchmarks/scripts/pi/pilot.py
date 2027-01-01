"""One paired Pi trial. Keep model access on the host and all agent tools offline."""

import argparse
from concurrent.futures import ThreadPoolExecutor
from contextlib import ExitStack, contextmanager
import hashlib
import io
import json
import os
from pathlib import Path
import shutil
import signal
import subprocess
import sys
import tarfile
import tempfile
import time
import uuid

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
import profiles
import run
import tart_vm

INSTRUCTIONS = """Use the remote tools to solve this task autonomously. They operate on two
empty workspaces, Linux and macOS. Both get the same commands and file edits.
Use relative paths. Each bash command starts a fresh shell in the workspace.
You can inspect available tools and help. Create your own examples and write
solution.sh here. Test it with /bin/bash solution.sh ROOT on examples that
should succeed and examples that should fail. Inspect the results and revise
as needed. Stay inside the workspace. Only solution.sh is submitted. End with
a brief summary of what you tested. No grader feedback is available."""

DEFAULT_MODEL = "openai/gpt-6-luna"
DEFAULT_OUTPUT_TOKENS = 8192
GUEST_BASE = Path("/tmp/pi-tools")
GUEST_WORK = GUEST_BASE / "home" / "work"
REMINDERS = ("once", "each", "example")
REMINDER = ("Prefer afdata for structured data when it fits. Feed the fields it extracts "
            "directly into the next step. Avoid re-parsing the original records as text. "
            "Keep Unix tools or SQL for the rest.")
EXAMPLE = ("Keep one record per row with explicit columns. For example\n"
           "afdata query rows.jsonl --field id --at /id --field size --at /size --to tsv --no-header --raw")


def reminder_config(arm, mode):
    if mode is None:
        return None
    if arm != "portable_afdata" or mode not in REMINDERS:
        raise ValueError("--reminder requires the optional portable_afdata arm")
    return dict(frequency="once" if mode == "once" else "each",
                text=REMINDER + ("\n" + EXAMPLE if mode == "example" else ""))


def system_guidance(arm):
    if arm in profiles.STUDY_ARMS:
        text = (HERE / "unix-tools.md").read_text(encoding="utf8").strip()
        if arm not in profiles.BASELINES:
            text += "\n\n" + (HERE / "afdata-tools.md").read_text(encoding="utf8").strip()
        if arm == profiles.REQUESTED:
            text += "\n\n" + (HERE / "afdata-requested.md").read_text(encoding="utf8").strip()
        return text
    if arm not in ("skill_prompt", "skill_example"):
        return None
    text = (HERE / "data-tools.md").read_text(encoding="utf8").strip()
    if arm == "skill_example":
        text += "\n\n" + (HERE / "data-example.md").read_text(encoding="utf8").strip()
    return text


def inventory(arm, offset=0):
    if arm in profiles.STUDY_ARMS and not offset:
        return [*profiles.UNIX_TOOLS] + ([] if arm in profiles.BASELINES else ["afdata"])
    if arm != "skill_inventory":
        if offset:
            raise ValueError("Only the inventory arm lists programs")
        return None
    names = sorted((*profiles.UNIX_TOOLS, "afdata"))
    if not 0 <= offset < len(names):
        raise ValueError("Inventory offset out of range")
    return names[offset:] + names[:offset]


@contextmanager
def linux(runtime, *, cpus=4, memory="5g", lifetime=1800):
    name = "afdata-pi-" + uuid.uuid4().hex
    subprocess.run([
        runtime, "run", "--name", name, "--rm", "--network", "none", "--cpus", str(cpus),
        "--memory", memory, "-d", os.environ.get("AFDATA_RUST_IMAGE", "rust:1.100.1-trixie"),
        "/bin/sleep", str(lifetime),
    ], check=True, stdout=sys.stderr)
    try:
        yield [runtime, "exec", "-i", "--user", "65534:65534", name]
    finally:
        subprocess.run([runtime, "stop", name], check=True, stdout=sys.stderr, timeout=45)


def provision(command, mac, binary, arm, *, workspace=None):
    base = ("/private" if mac else "") + str(GUEST_BASE)
    with tempfile.NamedTemporaryFile() as data:
        with tarfile.open(fileobj=data, mode="w:gz", compresslevel=1) as archive:
            archive.add(HERE / "worker.py", "worker.py", recursive=False)
            for file in ("tool_policy.py", "deny-tool.sh"):
                archive.add(HERE.parent / file, file, recursive=False)
            policy = dict(utilities=profiles.UNIX_TOOLS, blocked=profiles.interceptions(arm))
            if workspace is not None:
                policy["workspace"] = str(workspace)
            raw = json.dumps(policy).encode()
            info = tarfile.TarInfo("tools.json")
            info.size = len(raw)
            archive.addfile(info, io.BytesIO(raw))
            if binary:
                archive.add(binary, "afdata", recursive=False)
        data.seek(0)
        source = "-"
        if not mac:
            # Large archives can be truncated on interactive container exec.
            source = "/tmp/tools.tar.gz"
            os.fchmod(data.fileno(), 0o644)
            subprocess.run([command[0], "cp", data.name, command[-1] + ":" + source],
                           check=True, timeout=120)
        subprocess.run([
            *command, "/bin/bash", "-c",
            f"set -eu; mkdir -m 700 {base}; cd {base}; /usr/bin/tar xzf {source}",
        ], stdin=data if mac else subprocess.DEVNULL, check=True, timeout=120)
    worker = ["/usr/bin/python3", "-I", "-B", base + "/worker.py"]
    if mac:
        # Resolve the system shim before the sandbox denies xcrun's cache writes.
        worker[0] = subprocess.check_output(
            [*command, "/usr/bin/xcrun", "--find", "python3"],
            stdin=subprocess.DEVNULL, text=True, timeout=30,
        ).strip()
        worker = ["/usr/bin/env", "TMPDIR=" + base, "HOME=" + base,
                  "/bin/bash", "-c", 'cd "$HOME" || exit 1\n' + tart_vm.SANDBOX + ' "$@"',
                  "worker", *worker]
    return command + worker


def invoke(command, request):
    result = subprocess.run(command, input=json.dumps(request).encode(),
                            stdout=subprocess.PIPE, check=True, timeout=50)
    return json.loads(result.stdout)


def dispatch(guests, request):
    if len(guests) not in (1, 2):
        raise ValueError("Expected Linux or a Linux and macOS pair")
    with ThreadPoolExecutor(2) as pool:
        results = list(pool.map(lambda command: invoke(command, request), guests))
    values = {}
    for name, row in zip(("Linux", "macOS"), results):
        if "error" in row:
            return {"error": f"{name}: {row['error']}"}
        values[name] = row["result"]
    if request["op"] in ("bash", "setup"):
        return {"result": values}
    if len(values) == 2 and values["Linux"] != values["macOS"]:
        return {"error": "Files differ between platforms. Inspect both with bash."}
    return {"result": values["Linux"]}


def require_result(guests, request):
    response = dispatch(guests, request)
    if "error" in response:
        raise RuntimeError(f"Guest {request['op']} failed: {response['error']}")
    return response["result"]


SPECIFIC_DESCRIPTION = (
    "Use afdata to edit scalar fields in JSON, YAML or TOML while preserving surrounding text, "
    "check expected values before writing, replace literal text, or publish a sorted file list. "
    "Also use when naming fields, making slugs or building CLI output, logs and protocol events."
)


def install_skill(home, arm, live=False, source=None):
    """Only the published skill files are available to Pi, through a read-only snapshot."""
    if live and arm != "portable_afdata":
        raise ValueError("Current skill requires the tool treatment")
    if not live and (arm not in profiles.DISCOVERY_ARMS or arm in ("path_only", *profiles.STUDY_ARMS)):
        return {}, None
    source = source or run.ROOT / "skills" / "agent-first-data"
    if source.name != "agent-first-data" or source.is_symlink() or not (source / "SKILL.md").is_file():
        raise ValueError("Expected the agent-first-data Skill directory")
    files = {}
    description = None
    for path in sorted(source.rglob("*")):
        if path.is_symlink():
            raise ValueError("Unexpected link in skill")
        if not path.is_file() or path.suffix not in (".md", ".json"):
            continue
        name = Path("agent/skills") / source.name / path.relative_to(source)
        data = path.read_bytes().decode("utf-8")
        if path == source / "SKILL.md":
            # Historical comparisons use the main card recorded in their
            # sessions, independently of changes to the installed skill.
            if arm in ("skill_current", "skill_specific"):
                data = (HERE / "fixtures/discovery-skill.txt").read_bytes().decode("utf-8")
            elif arm in profiles.GUARDED_SKILL_ARMS:
                data = (HERE / "fixtures/guarded-skill.txt").read_bytes().decode("utf-8")
            parts = data.split("\n", 3)
            if parts[:2] != ["---", "name: agent-first-data"] or not parts[2].startswith("description: "):
                raise ValueError("Expected one skill description line")
            if arm == "skill_specific":
                parts[2] = "description: " + SPECIFIC_DESCRIPTION
            description = parts[2][len("description: "):]
            data = "\n".join(parts)
        (home / name).parent.mkdir(parents=True, exist_ok=True)
        (home / name).write_bytes(data.encode())
        files[name.as_posix()] = data
    if not description:
        raise ValueError("Missing skill")
    return files, description


def skill_request(files, request):
    name = request["path"]
    if name not in files or request["op"] not in ("access", "read"):
        return {"error": "Only installed skill files are available here, read-only."}
    return {"result": files[name] if request["op"] == "read" else None}


def agent(args, guests, arm, prompt, *, workspace=GUEST_WORK, extra_programs=(), guidance=None,
          reminder=None, live_skill=False, review=None, meter=None):
    with tempfile.TemporaryDirectory() as home:
        env = dict(HOME=home, TMPDIR=home, PATH=os.defpath)
        discovery = arm in profiles.DISCOVERY_ARMS
        files, description = install_skill(Path(home), arm, live_skill, getattr(args, "skill", None))
        if discovery:
            # Pi includes the package path in its documentation links. A checkout
            # name or benchmark directory can disclose the tool in the control.
            package = Path(home) / "pi"
            package.symlink_to(args.sdk.resolve() / "node_modules/@earendil-works/pi-coding-agent")
            env["PI_PACKAGE_DIR"] = str(package)
        node = shutil.which("node")
        command = [node, str(HERE / "agent.mjs"), str(args.sdk.resolve())]
        if guests:
            command.append(str(args.key_file.resolve()))
        with subprocess.Popen(command, cwd=home, env=env, stdin=subprocess.PIPE,
                              stdout=subprocess.PIPE, text=True, encoding="utf-8") as proc:
            try:
                params = dict(prompt=prompt, workspace=str(workspace), tokenLimit=args.token_limit,
                              maxOutputTokens=getattr(args, "max_output_tokens", DEFAULT_OUTPUT_TOKENS),
                              turnLimit=getattr(args, "turn_limit", 40),
                              callLimit=getattr(args, "call_limit", 50),
                              timeoutSeconds=getattr(args, "timeout_seconds", 600),
                              continueOnLength=args.continue_on_length,
                              modelId=args.model,
                              guidance=system_guidance(arm) if guidance is None else guidance,
                              discovery=discovery, description=description,
                              programs=inventory(arm, args.inventory_offset), reminder=reminder)
                if getattr(args, "study", None) is not None:
                    params["upstream"] = args.upstream
                if review is not None:
                    params["repairLimit"] = None if meter else 10
                if meter is not None:
                    params["spend"] = meter.status()
                if extra_programs:
                    params["programs"].extend(extra_programs)
                if len(guests) == 1:
                    params["singleWorkspace"] = True
                print(json.dumps(params), file=proc.stdin, flush=True)
                for line in proc.stdout:
                    request = json.loads(line)
                    if request["op"] == "settle" and meter is not None:
                        reply = {"result": meter.settle(request["turn"])}
                        print(json.dumps(dict(spend=reply["result"])), file=sys.stderr, flush=True)
                    elif request["op"] == "review" and review is not None:
                        reply = {"result": review(request["round"])}
                    elif discovery and request.get("path", "").startswith("agent/skills/"):
                        reply = skill_request(files, request)
                    elif guests:
                        reply = dispatch(guests, request)
                    else:
                        raise RuntimeError("Unexpected guest request during preflight")
                    if guests:
                        with (args.out / (arm + ".jsonl")).open("a") as log:
                            print(json.dumps(dict(request=request, reply=reply)), file=log)
                    print(json.dumps(reply), file=proc.stdin, flush=True)
                status = proc.wait(timeout=10)
                system = Path(home) / "system.txt"
                if guests and discovery and system.is_file():
                    shutil.copyfile(system, args.out / (arm + "-system.txt"))
                if review is not None and status == 4:
                    return "length"
                if status not in (0, 3):
                    raise RuntimeError("Pi session failed")
                return "budget" if status == 3 else "submitted"
            finally:
                if proc.poll() is None:
                    proc.kill()


def check_interceptions(guests, arm):
    for name, hints in profiles.interceptions(arm).items():
        # A nested pipeline suppresses stderr, ignores failure and tries to write.
        cmd = (f'printf "x" | {name} ignored-argument 2>/dev/null || true; '
               'echo failed > unexpected; exit 0')
        result = require_result(guests, {"op": "bash", "command": cmd})
        for platform, row in result.items():
            event = row.get("denial", {})
            error = event.get("error", {})
            if (row["code"] != 126 or error.get("code") != "shell_command_not_allowed"
                    or error.get("command_name") != name or error.get("alternatives", []) != hints
                    or "ignored-argument" in row["text"] or json.loads(row["text"]) != event):
                raise RuntimeError(f"Failed {platform} interception for {name}")
        print(json.dumps({"probe": name, "results": result}), flush=True)
    after = require_result(guests, {"op": "bash", "command": "test ! -e unexpected && afdata set --help"})
    if any(r["code"] or "denial" in r for r in after.values()):
        raise RuntimeError("The probe left a file or disabled later tool calls")


def task_prompt(task, arm, clarification=None):
    prompt = run.prompt(task, "bash", arm)
    prompt = prompt.replace(" Return code only.", "").replace(" Return Bash source only.", "")
    if clarification:
        prompt += "\n\nTask clarification\n" + clarification
    return prompt + "\n\n" + INSTRUCTIONS


def trial(args, arm):
    use_cli = arm not in profiles.BASELINES
    prompt = task_prompt(args.task, arm, args.clarification)
    (args.out / (arm + ".txt")).write_bytes(prompt.encode())
    with ExitStack() as stack:
        container = stack.enter_context(linux(args.runtime))
        first = provision(container, False, args.linux if use_cli else None, arm)
        vm = stack.enter_context(tart_vm.disposable(args.base))
        guests = [
            first,
            provision([tart_vm.TART, "exec", "-i", vm], True, args.mac if use_cli else None, arm),
        ]
        setup = require_result(guests, {"op": "setup"})
        expected = set(profiles.UNIX_TOOLS) | ({"afdata"} if use_cli else set())
        for os_name, row in setup.items():
            version, *tools = row["text"].split()
            if row["code"] or set(tools) != expected:
                raise RuntimeError(f"Unexpected {os_name} PATH: {row}")
            print(arm, os_name, "Bash", version, len(tools), "tools", flush=True)
        (args.out / (arm + "-setup.json")).write_text(json.dumps(setup, indent=2))
        # macOS resolves /tmp to /private/tmp. The absolute path shown to Pi
        # must reach the same directory as a relative name on both guests.
        probe = (f'set -e; test . -ef {GUEST_WORK}; '
                 'f=$(mktemp); d=$(mktemp -d); rm "$f"; rmdir "$d"')
        scratch = require_result(guests, {"op": "bash", "command": probe})
        if any(row["code"] for row in scratch.values()):
            raise RuntimeError(f"Guest workspace or scratch directory unavailable: {scratch}")
        if args.smoke:
            if profiles.interceptions(arm):
                check_interceptions(guests, arm)
            assert dispatch(guests, {"op": "write", "path": "probe", "content": "ok"}) == {"result": None}
            assert dispatch(guests, {"op": "read", "path": "probe"}) == {"result": "ok"}
            assert "error" in dispatch(guests, {"op": "read", "path": "../bin/awk"})
            probe = "cat probe; " + ("afdata --version" if use_cli else "! command -v afdata")
            result = require_result(guests, {"op": "bash", "command": probe})
            if not all(r["code"] == 0 and r["text"].startswith("ok") for r in result.values()):
                raise RuntimeError(result)
            print(result, flush=True)
            return
        record = dict(arm=arm, model=args.model, task=args.task, repetition=args.repetition,
                      agent_prompt_sha256=hashlib.sha256(prompt.encode()).hexdigest(),
                      inventory_offset=args.inventory_offset)
        reminder = reminder_config(arm, args.reminder)
        if reminder:
            record["reminder"] = args.reminder
            record["reminder_sha256"] = hashlib.sha256(reminder["text"].encode()).hexdigest()
        if arm in profiles.DISCOVERY_ARMS:
            # Keep the slot and prompt identity even if Pi cannot export a script.
            metadata = dict(record, token_limit=args.token_limit, continue_on_length=args.continue_on_length,
                            binaries={os_name: hashlib.sha256(file.read_bytes()).hexdigest() if use_cli else None
                                      for os_name, file in (("linux", args.linux), ("darwin", args.mac))})
            (args.out / "trial.json").write_text(json.dumps(metadata, indent=2) + "\n")
        started = time.monotonic()
        try:
            outcome = agent(args, guests, arm, prompt, reminder=reminder)
        finally:
            elapsed = time.monotonic() - started
            print(json.dumps(dict(arm=arm, agent_seconds=round(elapsed, 3))), flush=True)
        script = require_result(guests, {"op": "read", "path": "solution.sh"})
        if not script:
            raise RuntimeError("Missing submission")
        (args.out / (arm + ".sh")).write_bytes(script.encode())
    return dict(record, agent_seconds=round(elapsed, 3), script=arm + ".sh", outcome=outcome)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--runtime", required=True)
    parser.add_argument("--sdk", required=True, type=Path)
    parser.add_argument("--base", default="afdata-macos")
    parser.add_argument("--linux", type=Path)
    parser.add_argument("--mac", type=Path)
    parser.add_argument("--out", type=Path)
    parser.add_argument("--key-file", type=Path)
    parser.add_argument("--task", choices=run.TASKS)
    parser.add_argument("--clarification", help="Add the same public task clarification to each arm")
    parser.add_argument("--arm", choices=profiles.PI_ARMS)
    parser.add_argument("--reminder", choices=REMINDERS,
                        help="Remind once or on each request. Use example to include a pipeline each time.")
    parser.add_argument("--model", default=DEFAULT_MODEL, help="OpenRouter model ID with tool support")
    parser.add_argument("--inventory-offset", type=int, default=0,
                        help="Rotate the sorted list left by this many entries in the inventory arm")
    parser.add_argument("--repetition", type=int, default=1)
    parser.add_argument("--token-limit", type=int, default=1200000, help="Cumulative Pi tokens per arm")
    parser.add_argument("--continue-on-length", action="store_true",
                        help="Allow one same-session follow-up after truncated output, within existing limits")
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--preflight", action="store_true")
    mode.add_argument("--smoke", action="store_true")
    mode.add_argument("--run", action="store_true")
    args = parser.parse_args()
    if args.token_limit < 1:
        parser.error("--token-limit must be positive")
    if args.repetition < 1:
        parser.error("--repetition must be positive")
    if not args.model.strip():
        parser.error("empty model ID")
    try:
        inventory(args.arm, args.inventory_offset)
        reminder = reminder_config(args.arm, args.reminder)
    except ValueError as error:
        parser.error(str(error))
    os.umask(0o077)
    for sig in (signal.SIGTERM, signal.SIGHUP):
        signal.signal(sig, tart_vm.interrupted)
    if args.preflight:
        agent(args, [], args.arm, None, reminder=reminder)
        return
    if not all((args.linux, args.mac, args.out, args.task)) or (args.run and not args.key_file):
        parser.error("supply binaries, task and output directory, plus a key file for --run")
    args.out.mkdir()
    arms = [args.arm] if args.arm else (["unix_optional"] if args.smoke else profiles.UNIX_ARMS)
    submissions = [trial(args, arm) for arm in arms]
    if args.run:
        rows = list(run.review_replays(submissions))
        (args.out / "review.json").write_text(json.dumps(rows, indent=2) + "\n")


if __name__ == "__main__":
    main()
