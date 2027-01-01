"""Export only guest scores, hashes and session counters from the two public probes."""

import argparse
import json
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
from discovery import digest, require, rows
from pilot import inventory, system_guidance
from study import STUDY, table
from profiles import BASELINES
from transfer import OUTPUTS

PUBLIC = STUDY / "public"
METRICS = {"adoption": {"workflow_evidence", "adoption_math", "ranking_and_trends",
                        "traceability", "scope_and_caveats"}, "logs": {"summary"}}


def collect(root, controls):
    receipts = [r for r in rows(controls) if r.get("outcome") == "control"]
    for i, slot in enumerate(table(PUBLIC / "plan.csv"), 1):
        folder = root / f"trial-{i:02}"
        record = json.loads((folder / "result.json").read_text())
        events = list(rows(folder.with_suffix(".log")))
        turns = [r for r in events if "stopReason" in r]
        require(turns and all(r["model"] == slot["model"] and r["provider"] == "openrouter"
                              for r in turns), "Missing or unexpected model")
        arm = slot["arm"]
        programs = inventory(arm) + ["sha256sum"]
        if slot["task"] == "adoption":
            programs.append("eas")
        require([r["programs"] for r in events if "programs" in r] == [programs] and
                [r["visible"] for r in events if "visible" in r] == [[]], "Wrong tools or skills")
        system = (folder / (arm + "-system.txt")).read_text(encoding="utf8")
        guidance = system_guidance(arm)
        require(system.count(guidance) == 1 and "afdata" not in system.replace(guidance, "").lower(),
                "Unexpected system prompt")
        record["guidance_sha256"] = digest(guidance.encode())
        record.update(pi_turns=len(turns), tool_starts=sum("tool" in r and "calls" in r for r in events),
                      total_tokens=turns[-1]["tokens"], stop=turns[-1]["stopReason"])
        receipts.append(record)
    return receipts


def check(receipts):
    plan = table(PUBLIC / "plan.csv")
    controls = [(t, m) for t in METRICS for m in ("reference", "noop")]
    require(len(receipts) == len(plan) + len(controls), "Missing or duplicate public results")
    prompts = {}
    binaries = set()
    for i, r in enumerate(receipts):
        task = r["task"]
        require(prompts.setdefault(task, r["prompt_sha256"]) == r["prompt_sha256"],
                "Different public prompts")
        scores = r["scores"]
        require(set(scores) == METRICS[task] and all(0 <= x <= 1 for x in scores.values()),
                "Missing or invalid score")
        require(abs(r["mean"] - sum(scores.values()) / len(scores)) < 1e-10, "Incorrect mean")
        require(r["passed"] == (r["outcome"] in ("submitted", "control") and
                                all(x == 1 for x in scores.values())), "Incorrect pass")
        require(set(r["outputs"]) <= set(OUTPUTS[task]), "Unknown deliverable")
        if r["passed"]:
            require(set(r["outputs"]) == set(OUTPUTS[task]), "Missing output for pass")
        if i < len(controls):
            require((task, r["model"]) == controls[i] and r["outcome"] == "control" and
                    all(x == int(r["model"] == "reference") for x in scores.values()),
                    "Invalid calibration")
            continue
        slot = plan[i - len(controls)]
        require(all(r[k] == value for k, value in slot.items()), "Public slot changed")
        require(r["guidance_sha256"] == digest(system_guidance(r["arm"]).encode()),
                "Changed guidance")
        require(r["outcome"] in ("submitted", "budget", "interrupted"), "Invalid outcome")
        require(r["pi_turns"] > 0 and r["tool_starts"] >= 0 and r["total_tokens"] > 0 and
                (r["outcome"] != "submitted" or r["stop"] == "stop"), "Incomplete session")
        require(bool(r["binary_sha256"]) == (r["arm"] not in BASELINES), "Wrong tool availability")
        if r["binary_sha256"]:
            binaries.add(r["binary_sha256"])
    require(len(binaries) == 1, "Binary changed")
    for r in receipts[len(controls):]:
        print(r["task"], r["model"], r["arm"], r["outcome"], r["mean"], int(r["passed"]))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--export", nargs=3, type=Path, metavar=("RUNS", "CONTROLS", "OUTPUT"))
    args = parser.parse_args()
    if args.export:
        root, controls, output = args.export
        receipts = collect(root, controls)
        check(receipts)
        with output.open("x", encoding="utf8") as stream:
            json.dump(receipts, stream, indent=2)
            stream.write("\n")
    else:
        check(json.loads((PUBLIC / "results.json").read_text()))


if __name__ == "__main__":
    main()
