"""Guest-only batch grader for the Windows PowerShell supplement."""

from concurrent.futures import ThreadPoolExecutor
from dataclasses import replace
import ctypes
import json
import os
from pathlib import Path
import sys

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import exercises
import robust_cases
import run


def public_cases(task):
    def encode(tree):
        if tree is None:
            return None
        return {k: v.encode() if isinstance(v, str) else v for k, v in tree.items()}

    for case in exercises.examples(task):
        steps = tuple(replace(s, changes=encode(s.changes), writes=encode(s.writes)) for s in case.steps)
        yield "public", replace(case, before=encode(case.before), after=encode(case.after), steps=steps)


def grade(item):
    task = item["task"]
    samples = (list(public_cases(task)) if item["public"] else
               [*robust_cases.variants(task, windows=True),
                *robust_cases.variants(task, keys_only=True, windows=True)])
    with run.trial_directory(HERE) as d:
        script = d / "candidate.ps1"
        script.write_bytes(item["script"].encode("utf-8-sig"))
        trial = run.grade(task, script, item["arm"], item["model"], 1, HERE / "afdata.exe",
                          skill=HERE / "skill.md", audit_cli=item["audit"], timeout=20,
                          case_list=[case for _, case in samples],
                          capture_output=item["public"] and item.get("trace", False))
    if len(trial["cases"]) != len(samples):
        raise RuntimeError("Incomplete Windows trial")
    for (suite, _), result in zip(samples, trial["cases"]):
        result["suite"] = suite
    trial.update(slot=item["slot"], guest_os=sys.getwindowsversion().build)
    return trial


if __name__ == "__main__":
    if os.name != "nt" or not HERE.name.startswith("afd-"):
        raise SystemExit("Requires an isolated Windows guest")
    # The guest agent may start us without a console. Set the code page
    # before any -File parser runs, for every arm, including non-ASCII errors.
    console = ctypes.WinDLL("kernel32", use_last_error=True)
    if not console.GetConsoleOutputCP() and not console.AllocConsole():
        raise ctypes.WinError(ctypes.get_last_error())
    if not console.SetConsoleOutputCP(65001) or not console.SetConsoleCP(65001):
        raise ctypes.WinError(ctypes.get_last_error())
    run.TASKS.update(robust_cases.TASKS)
    batch = HERE / sys.argv[1]
    items = json.loads(batch.read_bytes())
    with ThreadPoolExecutor(max_workers=int(sys.argv[2])) as pool:
        results = list(pool.map(grade, items))
    batch.with_suffix(".out").write_bytes(json.dumps(results).encode())
