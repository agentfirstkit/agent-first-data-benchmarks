"""Closed, single-operation profiles for the script experiment only."""

import json
import re

TASKS = ("artifacts", "matrix", "packages", "inventory")
ARMS = ("enforce", "repair", "argv", "argv-repair")
HEADER = "param([string]$Root)"
EXIT = "exit $LASTEXITCODE"
COMMANDS = (("set",), ("query",), ("file", "stage"), ("file", "list"))
PATH_FLAGS = {"--directory", "--destination", "--output-file"}
FLAGS = {
    "--require-existing",
    "--relative","--replace",
    "--recursive",
    "--nonempty",
    "--sort",
    "--verify-content",
}
VALUES = {
    "--select",
    "--require-count",
    "--require-type",
    "--name",
    "--suffix",
    "--expect", "--equals-json",
    "--json",
}
ATOM = re.compile(r"[a-zA-Z0-9_./-]+")
RELATIVE = re.compile(r"[a-zA-Z0-9_.-]+(?:/[a-zA-Z0-9_.-]+)*")


class Blocked(ValueError):
    """The candidate cannot be represented in the closed profile."""


def instructions(shell, arm):
    if arm.startswith("argv"):
        form = """Return raw JSON only, without Markdown fences. The first element must equal "afdata".
Each word is a separate string, including numbers. Example shape: ["afdata","set","config.json","/count","--json","5"].
ROOT is the working directory. File and directory operands are relative paths, e.g. "data/file.json". No shell syntax."""
    else:
        form = (
            'Exactly one line starting with afdata. Quote every filesystem operand as "$1/path".'
            if shell == "bash"
            else f'Exactly three lines. First {HEADER}, then one line starting with afdata, then {EXIT}. Quote every filesystem operand as "$Root/path".'
        )
        form += " Separate arguments with spaces. All other arguments are unquoted literal words. No comments, fences, shebang, variables beyond the specified paths, or other statements."
    return f"""{form}
Only one operation is permitted: set, query, file list or file stage. Allowed flags: {", ".join(sorted(PATH_FLAGS | FLAGS | VALUES))}. Use / separators. Literal tokens use ASCII letters, digits, dot, underscore, slash and dash."""


def check_path(path):
    if (
        not RELATIVE.fullmatch(path)
        or path.startswith("-")
        or any(not part.strip(".") or part.endswith(".") for part in path.split("/"))
    ):
        raise Blocked("Expected a relative path without traversal or trailing dots")


def parse(source, shell, arm):
    if arm not in ARMS or shell not in ("bash", "powershell"):
        raise ValueError("unknown profile or shell")
    if len(source) > 8192:
        raise Blocked("Use a single short operation")
    if arm.startswith("argv"):
        try:
            words = json.loads(source)
        except (ValueError, RecursionError) as error:
            raise Blocked(
                "Return only a JSON array, without Markdown or code fences"
            ) from error
        if not isinstance(words, list) or not all(isinstance(w, str) for w in words):
            raise Blocked("Expected a JSON array of strings")
    else:
        lines = source.replace("\r\n", "\n").strip(" \n").split("\n")
        if shell == "powershell":
            if len(lines) != 3 or lines[0] != HEADER or lines[-1] != EXIT:
                raise Blocked(
                    "Use the exact PowerShell parameter and exit lines around one command"
                )
            lines = lines[1:2]
        if (
            len(lines) != 1
            or not lines[0].isascii()
            or any(ord(c) < 32 for c in lines[0])
        ):
            raise Blocked("Use one printable ASCII command line")
        words = lines[0].split()
    if not words or words[0] != "afdata":
        raise Blocked(
            "First token must be afdata. Put each argument in its own array element or shell word"
        )
    command = next((c for c in COMMANDS if tuple(words[1 : len(c) + 1]) == c), None)
    if not command:
        raise Blocked("Use set, query, file list or file stage")
    args = iter(words[1 + len(command) :])
    result = list(command)

    def operand(path=False):
        word = next(args, None)
        if not word:
            raise Blocked("Missing operand")
        if path:
            if not arm.startswith("argv"):
                prefix = '"$1/' if shell == "bash" else '"$Root/'
                if not word.startswith(prefix) or not word.endswith('"'):
                    raise Blocked(
                        "Use the specified double-quoted ROOT path for each filesystem operand"
                    )
                word = word[len(prefix) : -1]
            check_path(word)
        elif not ATOM.fullmatch(word) or word.startswith("--"):
            raise Blocked("Use unquoted literal values without shell expressions")
        result.append(word)

    if command in (("set",), ("file", "list")):
        operand(True)
    if command == ("set",):
        operand()
    for flag in args:
        if flag not in FLAGS | PATH_FLAGS | VALUES:
            raise Blocked(
                "Unexpected argument or disallowed option. Use only the listed flags"
            )
        result.append(flag)
        if flag not in FLAGS:
            operand(flag in PATH_FLAGS)
    return result


def correction(original, source, reason):
    return (
        original
        + "\nPrevious candidate:\n"
        + source
        + "\nRejected by policy: "
        + str(reason)
        + "\nReturn a corrected candidate only."
    )
