"""Freeze a prompt matrix and sample independent OpenRouter responses.
Reads one private key file only for sampling. Never executes a response.
"""

import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
from pathlib import Path
import random
import re
import stat
import sys
import urllib.error
import time
import urllib.request

sys.path.insert(0, str(Path(__file__).resolve().parent))
import joint
import profiles

ROOT = Path(__file__).resolve().parents[2]
ENDPOINT = "https://openrouter.ai/api/v1/chat/completions"


def digest(data):
    return hashlib.sha256(data).hexdigest()


def save(path, data):
    with path.open("x", encoding="utf8") as out:
        json.dump(data, out, indent=2, ensure_ascii=False)


def plan(args):
    skill = (ROOT / "skills/agent-first-data/SKILL.md").read_text(encoding="utf8")
    old = (args.directory / "previous.md").read_text(encoding="utf8") if args.previous else None
    override = (args.directory / "alternate.md").read_text(encoding="utf8") if args.alternate else None
    prompts = {}
    for line in (args.directory / "prompts.jsonl").read_text(encoding="utf8").splitlines():
        r = json.loads(line)
        key = r["task"], r["arm"]
        if key in prompts:
            raise ValueError("Duplicate task and arm")
        prompts[key] = r["prompt"]
    routes = json.loads(args.routes.read_text(encoding="utf8"))
    if not routes or any(set(r) - {"model", "reasoning", "provider"} or not r["model"]
                         for r in routes.values()):
        raise ValueError("Expected named routes with model and optional provider and reasoning")
    jobs = []
    tasks = args.tasks or list(dict.fromkeys(task for task, _ in prompts))
    if not tasks or any((t, a) not in prompts for t in tasks for a in args.arms):
        raise ValueError("Missing task or condition. Export fresh guest prompts for the entire plan.")
    for task in tasks:
        for arm in args.arms:
            prompt = prompts[task, arm]
            cards = [("current", prompt)]
            if arm not in profiles.BASELINES and (override is not None or (arm == "minimal" and old is not None)):
                if prompt.count(skill) != 1:
                    raise ValueError("Skill changed since exporting prompts")
                if override is not None:
                    cards = [("alternate", prompt.replace(skill, override))]
                else:
                    cards.append(("previous", prompt.replace(skill, old)))
            for card, message in cards:
                for rep in range(1, args.repetitions + 1):
                    for route in routes:
                        jobs.append(dict(task=task, arm=arm, repetition=rep, card=card, route=route,
                                         prompt=message, prompt_sha256=digest(message.encode())))
    random.Random(args.seed).shuffle(jobs)
    for i, job in enumerate(jobs):
        job["id"] = f"job{i:03}"
    files = ["profiles.py", "tasks.py", "everyday.py", "composition.py", "blind.py", "pipelines.py",
             "paired.py", "run.py", "fixtures.py", "delivery.py", "joint.py", "sample_openrouter.py",
             "guest.py", "tart_vm.py", "campaign.py", "paired_evidence.py",
             "audit-cli.sh", "deny-tool.sh", "preflight.py", "assess.py"]
    return dict(routes=routes, endpoint=ENDPOINT, seed=args.seed, max_tokens=args.tokens, jobs=jobs,
                files={n: digest(Path(__file__).with_name(n).read_bytes()) for n in files})


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args):
        raise ValueError("Endpoint redirected")


def sample(config, directory, job, token):
    name = job["id"]
    match = re.fullmatch(r"job\d+(?:r([1-9]\d*))?", name)
    if not match or int(match[1] or 0) >= profiles.attempt_limit(job["arm"]):
        raise ValueError("Invalid sample id")
    messages = job.get("messages")
    if messages is None:
        stamp = digest(job["prompt"].encode())
        messages = [dict(role="user", content=job["prompt"])]
    else:
        stamp = joint.receipt(messages)
        if (len(messages) != 1 + 2 * int(match[1] or 0)
                or messages[0]["content"] != job["prompt"]
                or any(m["role"] != ("user" if i % 2 == 0 else "assistant") for i, m in enumerate(messages))):
            raise ValueError("Incomplete message history")
    if stamp != job["prompt_sha256"]:
        raise ValueError("Modified prompt")
    if config["endpoint"] != ENDPOINT:
        raise ValueError("Unexpected endpoint")
    payload = dict(config["routes"][job["route"]], max_tokens=config["max_tokens"],
                   messages=messages)
    request = urllib.request.Request(ENDPOINT, json.dumps(payload).encode(),
                                     {"Content-Type": "application/json", "Authorization": "Bearer " + token})
    start = time.monotonic()
    result = {"id": name, "prompt_sha256": job["prompt_sha256"]}
    try:
        client = urllib.request.build_opener(urllib.request.ProxyHandler({}), NoRedirect())
        for attempt in range(3):
            try:
                with client.open(request, timeout=300) as response:
                    data = json.load(response)
                break
            except urllib.error.HTTPError as exc:
                if attempt == 2 or exc.code not in (429, 502, 503, 504):
                    raise
                time.sleep(2 ** (attempt + 1))
        choice, usage = data["choices"][0], data["usage"]
        raw, finish = choice["message"].get("content") or "", choice["finish_reason"]
        result.update(model=data["model"], provider=data.get("provider"), usage=usage,
                      attempts=attempt + 1, request_sha256=digest(request.data),
                      finish=finish, response_sha256=digest(raw.encode()))
        with (directory / (name + ".txt")).open("x", encoding="utf8") as out:
            out.write(raw)
        block = re.fullmatch(r"\s*```[^\n]*\n(.*?)\n```\s*", raw, re.S)
        source = block[1] + "\n" if block else raw
        if source.strip() and "```" not in source and finish == "stop":
            with (directory / (name + ".sh")).open("xb") as out:
                out.write(source.encode())
            result.update(script_sha256=digest(source.encode()))
    except (OSError, ValueError, KeyError) as exc:
        result.update(error=type(exc).__name__, http_status=getattr(exc, "code", None))
    result["seconds"] = round(time.monotonic() - start, 3)
    save(directory / (name + ".json"), result)
    print(name, job["task"], job["arm"], result.get("finish", result.get("error")),
          result.get("usage"), result["seconds"], flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--routes", type=Path)
    parser.add_argument("--key-file", type=Path, help="Owner-only file, one line. Never put a key in argv.")
    parser.add_argument("--tasks", nargs="+", default=[], help="Default to all exported tasks")
    parser.add_argument("--arms", choices=profiles.ARMS, nargs="+", default=profiles.DEFAULT_ARMS)
    cards = parser.add_mutually_exclusive_group()
    cards.add_argument("--previous", action="store_true", help="Add a minimal arm with previous.md")
    cards.add_argument("--alternate", action="store_true", help="Substitute alternate.md for the installed guidance")
    parser.add_argument("--seed", type=int, default=357901)
    parser.add_argument("--repetitions", type=int, default=2)
    parser.add_argument("--tokens", type=int, default=12000)
    parser.add_argument("--workers", type=int, default=6)
    parser.add_argument("--resume", type=Path, help="Existing plan. Never retry recorded failures.")
    args = parser.parse_args()
    if args.resume:
        config = json.loads(args.resume.read_text())
    else:
        if args.previous and "minimal" not in args.arms:
            parser.error("--previous belongs to the historical minimal condition")
        if len(set(args.arms)) != len(args.arms):
            parser.error("Expected distinct arms")
        if not args.routes or args.repetitions < 1 or len(set(args.tasks)) != len(args.tasks):
            parser.error("Provide routes, distinct tasks and positive repetitions")
        config = plan(args)
        save(args.directory / "plan.json", config)
    if not args.key_file:
        print("Frozen jobs", len(config["jobs"]))
        return
    if args.key_file.is_symlink() or not args.key_file.is_file() or stat.S_IMODE(args.key_file.stat().st_mode) & 0o077:
        parser.error("Use an owner-only regular key file")
    token = args.key_file.read_text(encoding="ascii").strip()
    if not token or any(c.isspace() for c in token):
        parser.error("Expected a single credential")
    remaining = [j for j in config["jobs"] if not (args.directory / (j["id"] + ".json")).exists()]
    with ThreadPoolExecutor(max_workers=args.workers) as pool:
        list(pool.map(lambda job: sample(config, args.directory, job, token), remaining))


if __name__ == "__main__":
    main()
