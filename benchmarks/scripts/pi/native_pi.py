"""Run unmodified Pi CLI in a separate offline Linux guest per session."""

import json
from pathlib import Path
import subprocess
import tarfile
import tempfile
import threading
import time

import operation_audit
import pilot
import robust
from robust_results import require
from transfer import admin, container_command, install

HERE = Path(__file__).resolve().parent
HOME = pilot.GUEST_BASE / "home"
AGENT = HOME / ".pi/agent"
CARD = AGENT / "skills/agent-first-data/SKILL.md"
NODE_IMAGE = "node:26.15.1-trixie-slim"
PI = "/opt/pi/node_modules/@earendil-works/pi-coding-agent/dist/bundle/cli.js"
AVAILABILITY = ("The following PATH programs are installed for this task and available when grading "
                "in the Linux grader. They are allowed in solution.sh. Choose the ones that fit.")


def required_guidance(filename, shell):
    return f"""Read the agent-first-data Skill first. You MUST use afdata in {filename} for every
supported data operation. Use its results in the solution. Use {shell} for
orchestration and steps afdata cannot perform.
Help, version checks, dummy calls and unused results do not count. If no required
operation is supported, explain why in a final JSON object with the single
field afdata_unavailable."""


REQUIRED = required_guidance("solution.sh", "Bash or other allowed tools")
FLAGS = ["--offline", "--mode", "json", "--print", "--no-extensions", "--no-mcp",
         "--no-context-files", "--no-prompt-templates", "--no-approve", "--no-themes",
         "--session-id", "work", "--tools", "read,bash,edit,write", "--provider", "openrouter"]


def bundle(runtime, sdk, dest):
    """Copy the Linux Node executable and the fixed dependency tree, never the host HOME."""
    with tempfile.TemporaryDirectory(dir=dest.parent) as scratch:
        node = Path(scratch) / "node"
        with node.open("wb") as out:
            subprocess.run([runtime, "run", "--network", "none", "--rm", NODE_IMAGE, "cat",
                            "/usr/local/bin/node"], stdin=subprocess.DEVNULL, stdout=out, check=True, timeout=120)
        node.chmod(0o755)
        archive = Path(scratch) / "pi.tar"
        with tarfile.open(archive, "w") as tar:
            tar.add(node, "opt/pi/node")
            tar.add(HERE / "native_guest.py", "opt/pi/gateway.py")
            for file in sorted((sdk / "node_modules").rglob("*")):
                if file.is_file() and not file.is_symlink():
                    tar.add(file, "opt/pi/" + file.relative_to(sdk).as_posix(), recursive=False)
        archive.replace(dest)


def provision(args, guest, task, arm):
    _, workspace, extra = robust.setup(args, guest, arm, task)
    programs = pilot.inventory(arm) + extra
    admin_guest = admin(guest)
    subprocess.run([args.runtime, "cp", args.archive, guest[-1] + ":/opt/pi.tar"],
                   check=True, timeout=120, stdout=subprocess.DEVNULL)
    container_command(admin_guest, ["tar", "xf", "/opt/pi.tar", "-C", "/"])
    container_command(admin_guest, ["chmod", "-R", "a+rX", "/opt/pi"])
    env = dict(HOME=str(HOME), TMPDIR=str(HOME), SHELL="/bin/bash", PATH=str(pilot.GUEST_BASE / "bin"),
               OPENROUTER_API_KEY="guest-only", PI_CODING_AGENT_DIR=str(AGENT), PI_OFFLINE="1")
    target = args.target
    guidance = "\n\n".join([target.guidance, target.availability, ", ".join(programs)])
    if arm == "portable_afdata":
        guidance += "\n\n" + target.required
    command = ["/opt/pi/node", PI, *FLAGS, "--model", args.model, "--append-system-prompt", guidance]
    config = dict(env=env, workspace=str(workspace), command=command)
    install(admin_guest, {"opt/pi/task.json": json.dumps(config).encode()})
    url = "http://127.0.0.1:8080/v1"
    model = dict(id=args.model, name=args.model, api="openai-completions", baseUrl=url, input=["text"],
                 reasoning=False, contextWindow=262144, maxTokens=args.limits["max_output_tokens"])
    models = dict(providers=dict(openrouter=dict(api=model["api"], baseUrl=url, models=[model])))
    settings = dict(retry=dict(enabled=False), compaction=dict(enabled=False), shellPath="/bin/bash")
    files = {"models.json": json.dumps(models).encode(), "settings.json": json.dumps(settings).encode()}
    if arm == "portable_afdata":
        for file in args.skill.rglob("*"):
            if file.is_file():
                require(not file.is_symlink(), "Unexpected link in installed Skill")
                files["skills/agent-first-data/" + file.relative_to(args.skill).as_posix()] = file.read_bytes()
    install(guest, {str(AGENT / name).lstrip("/"): data for name, data in files.items()})
    return workspace, programs


def append(path, event):
    with path.open("a", encoding="utf8") as stream:
        print(json.dumps(event), file=stream)


def exchange(guest, prompt, respond, observe, timeout, diagnostics):
    """Forward only model requests. Never interpret tool arguments on the host."""
    with diagnostics.open("ab") as errors, subprocess.Popen(
            [*admin(guest), "/usr/bin/python3", "-I", "-B", "/opt/pi/gateway.py", prompt],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=errors, start_new_session=True) as process:
        timer = threading.Timer(max(0, timeout), process.kill)
        timer.start()
        end = None
        try:
            for line in process.stdout:
                item = json.loads(line)
                if "completion" in item:
                    data = respond(item["completion"])
                    if data is None:
                        return "budget"
                    process.stdin.write(json.dumps(dict(data=data)).encode() + b"\n")
                    process.stdin.flush()
                else:
                    if item["event"]["type"] == "agent_end":
                        end = item["event"]["stop"]
                    observe(item["event"])
            if not process.wait() and end in ("stop", "length"):
                return end
            if not timer.is_alive():
                return "timeout"
            raise RuntimeError(f"Pi did not finish. See {diagnostics}")
        except BrokenPipeError:
            if not timer.is_alive():
                return "timeout"
            raise
        finally:
            timer.cancel()
            if process.poll() is None:
                process.kill()


def solution(guest, workspace, filename="solution.sh"):
    # Only regular UTF-8 submissions may cross the guest boundary.
    reader = """import os, stat, sys
fd = os.open(sys.argv[1], os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
if stat.S_ISREG(os.fstat(fd).st_mode):
    body = os.read(fd, 65537)
    if len(body) <= 65536:
        sys.stdout.buffer.write(body.decode().encode())
"""
    result = subprocess.run([*guest, "/usr/bin/python3", "-I", "-B", "-c", reader,
                             str(workspace / filename)], capture_output=True, timeout=15)
    return result.stdout if not result.returncode else b""


def record_tools(folder, arm, log, card=CARD, platform="Linux"):
    calls = {}
    trace = folder / (arm + ".jsonl")
    trace.touch()

    def observe(event):
        if event["type"] == "agent_end":
            (folder / "answer.txt").write_text(event["answer"], encoding="utf8")
            return
        key = event["toolCallId"]
        op = event["toolName"]
        if event["type"] == "tool_execution_start":
            calls[key] = event["args"]
            append(log, dict(calls=True, tool=op))
            return
        request = dict(calls.pop(key), op=op)
        if (str(request.get("path", "")).replace("\\", "/") in
                (str(card).replace("\\", "/"), "~/" + str(CARD.relative_to(HOME)))):
            request["path"] = "agent/skills/agent-first-data/SKILL.md"
        output = "".join(p["text"] for p in event["result"]["content"] if p["type"] == "text")
        if op == "bash":
            output = {platform: {"text": output, "code": int(event["isError"])}}
        reply = {"error" if event["isError"] and op != "bash" else "result": output}
        append(trace, dict(request=request, reply=reply))
    return observe


def exception_reason(answer):
    try:
        obj = json.loads(answer)
    except ValueError:
        return None
    if isinstance(obj, dict) and set(obj) == {"afdata_unavailable"}:
        reason = obj["afdata_unavailable"]
        if isinstance(reason, str) and reason.strip():
            return reason.strip()


def review_script(args, task, arm, source, answer):
    """Give feedback only on exposed fixtures. Hidden grades never reach Pi."""
    if not source:
        return "Save a complete UTF-8 solution.sh under 65536 bytes.", [], None
    required = arm == "portable_afdata"
    with pilot.linux(args.runtime, **robust.transfer.resources(task)) as guest:
        worker, work, _ = robust.setup(args, guest, arm, task)
        if required:
            operation_audit.enable(guest)
        pilot.require_result([worker], dict(op="write", path="solution.sh", content=source.decode()))
        if task in robust.EXTERNAL:
            result = pilot.require_result([worker], dict(op="bash", command="/bin/bash solution.sh"))["Linux"]
            failure = ("Public execution failed.\n" + result["text"][-650:]) if result["code"] else None
        else:
            failure = robust.visible_check(args, guest, work, task, arm, source.decode())
        calls = operation_audit.operations(guest) if required else []
    reason = exception_reason(answer) if required and not calls else None
    if required and not calls and not reason:
        failure = ((failure or "") + "\nNo successful afdata data operation was observed in public checks. "
                   "Use it for a required operation. If public examples cannot exercise the relevant branch "
                   "or the task is impossible with afdata, explain in the afdata_unavailable field as instructed.")
    return failure, calls, reason


class Bash:
    platform = "linux"
    shell = "Linux Bash"
    filename = "solution.sh"
    availability = AVAILABILITY
    required = REQUIRED
    guidance = pilot.system_guidance("portable_unix")
    review = staticmethod(review_script)

    def __init__(self, args):
        self.args = args
        self.binary = args.linux

    def prompt(self, task):
        return robust.prompts_for(self.args, task)[1]

    @staticmethod
    def encode(source):
        return source


def run_slot(args, row, folder, gateway):
    task = row["task"]
    skill = row["condition"] == "required"
    arm = "portable_afdata" if skill else "portable_unix"
    log = folder.with_suffix(".log")
    target = args.target
    filename = target.filename
    prompt = target.prompt(task)
    require(robust.sha(prompt.encode()) == row["prompt_sha256"], "Task changed")
    (folder / "prompt.txt").write_text(prompt, encoding="utf8")
    info = dict(row, model=args.model, **args.limits, max_repairs=None, reviews=[], upstream=args.upstream,
                binary_sha256=robust.sha(target.binary.read_bytes()) if skill else None)
    append(log, dict(pi=args.calibration["pi"], model=args.model, tokenLimit=args.limits["token_limit"],
                     turnLimit=args.limits["turn_limit"], callLimit=args.limits["call_limit"],
                     maxOutputTokens=args.limits["max_output_tokens"], timeoutSeconds=args.limits["timeout_seconds"]))
    timeout = args.limits["timeout_seconds"]
    with pilot.linux(args.runtime, **robust.transfer.resources(task), lifetime=timeout + 600) as guest:
        workspace, programs = provision(args, guest, task, arm)
        if getattr(args, "cfg", None) and target.platform == "linux":
            runtime = container_command(guest, ["/opt/pi/node", "-p",
                "JSON.stringify({os:process.platform,arch:process.arch,node:process.version})"])
            version = container_command(guest, ["/bin/bash", "--noprofile", "--norc", "-c",
                                                'printf %s "$BASH_VERSION"']).decode()
            info["runtime"] = dict(json.loads(runtime), shell="/bin/bash", version=version)
            require(info["runtime"]["os"] == "linux" and version, "Wrong Bash runtime")
            append(log, dict(runtime=info["runtime"]))
        append(log, dict(programs=programs))
        observe = record_tools(folder, arm, log)
        started = time.monotonic()
        while True:
            remaining = started + timeout - time.monotonic()
            end = "budget" if gateway.status()["exhausted"] else "timeout" if remaining <= 0 else exchange(
                guest, prompt, gateway.respond, observe, remaining, folder / "pi.stderr")
            source = solution(guest, workspace, filename)
            if source:
                source = target.encode(source)
                (folder / filename).write_bytes(source)
            else:
                (folder / filename).unlink(missing_ok=True)
            status = gateway.status()
            if status["over"] or end in ("budget", "timeout"):
                append(log, dict(limit="timeout" if end == "timeout" else "usd"))
                outcome = "budget"
                break
            if end == "length":
                outcome = "length"
                break
            answer = (folder / "answer.txt").read_text(encoding="utf8")
            failure, calls, reason = target.review(args, task, arm, source, answer)
            n = len(info["reviews"])
            review = dict(number=n, passed=failure is None, sha256=robust.sha(source), bytes=len(source))
            review.update(operations=calls, exception=reason)
            info["reviews"].append(review)
            append(log, dict(submission=n, passed=review["passed"]))
            (folder / f"draft-{n}{Path(filename).suffix}").write_bytes(source)
            if failure is None:
                outcome = "submitted"
                break
            prompt = f"Public check after submission {n} failed. Repair {filename} and test again.\n{failure}"
        if source:
            info.update(script_sha256=robust.sha(source), script_bytes=len(source), lines=len(source.splitlines()))
        info.update(outcome=outcome, seconds=round(time.monotonic() - started, 2), spend=status)
        robust.save(folder / "session.json", info)
    gateway.reconcile()
