"""Inspect a sampling plan as data before authorizing any guest execution.

Emit a command and redirection inventory for each completed Bash response.
This controller uses shfmt as a parser. It does not execute a response or
grant clearance. Consult the source for computed commands and arguments.
"""

import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess


def inventory(source):
    process = subprocess.run(
        ["shfmt", "-ln", "bash", "-to-json"], input=source,
        capture_output=True, timeout=20, check=False,
    )
    if process.returncode:
        return dict(parse_error=process.stderr.decode("utf-8", "replace")[:512])

    def fragment(node):
        return source[node["Pos"]["Offset"]:node["End"]["Offset"]].decode("utf-8", "replace")

    commands, redirects, functions = [], [], []
    stack = [json.loads(process.stdout)]
    while stack:
        node = stack.pop()
        if isinstance(node, list):
            stack.extend(reversed(node))
        if not isinstance(node, dict):
            continue
        stack.extend(reversed(node.values()))
        args = node.get("Args")
        if node.get("Type") == "CallExpr" and args:
            commands.append([fragment(arg) for arg in args])
        if node.get("Type") == "FuncDecl":
            functions.append(fragment(node["Name"]))
        for redirect in node.get("Redirs", []):
            redirects.append([redirect["Op"], fragment(redirect["Word"])])
    return dict(commands=commands, redirects=redirects, functions=functions)


def records(plan):
    for job in json.loads(plan.read_text(encoding="utf-8"))["jobs"]:
        name = job["id"]
        if not re.fullmatch(r"job\d+(?:r\d+)?", name):
            raise ValueError("Invalid sample id")
        record = plan.parent / (name + ".json")
        if not record.exists():
            continue
        response = json.loads(record.read_text(encoding="utf-8"))
        if response["id"] != name or response["prompt_sha256"] != job["prompt_sha256"]:
            raise ValueError("Mismatched response")
        if "script_sha256" not in response:
            continue
        path = plan.parent / (name + ".sh")
        if path.is_symlink() or not path.is_file():
            raise ValueError("Expected a regular Bash source file")
        source = path.read_bytes()
        digest = hashlib.sha256(source).hexdigest()
        if digest != response["script_sha256"]:
            raise ValueError("Changed response")
        yield dict(id=name, sha256=digest, arm=job["arm"], task=job["task"], **inventory(source))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("plan", type=Path)
    for record in records(parser.parse_args().plan):
        print(json.dumps(record))
