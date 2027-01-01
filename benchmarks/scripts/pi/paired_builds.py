"""Prepare, schedule and compare two builds on matched Pi tasks. Only sample calls a provider."""

import argparse
import csv
from decimal import Decimal
import json
import os
from pathlib import Path
import subprocess
import sys

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from robust import cohort, planned_slots, registered_provider, save, sha, study_limits
from robust_costs import check_snapshot
from robust_progress import progress, write_table
from robust_results import STUDY, check_controls, load, require
from robust_review import aligned_plans

DESIGN = STUDY.parent / "compact" / "study.json"
BUILDS = ("baseline", "candidate")


def design():
    doc = load(DESIGN)
    (group,) = doc["cohorts"].values()
    for model in group["models"]:
        cohort(doc, model)
    return doc, group


def schedule(doc, group):
    """Keep each model's slots serial. Alternate the first build by task and model."""
    width = len(group["conditions"])
    for i, task in enumerate(doc["tasks"]):
        for j, model in enumerate(sorted(group["models"])):
            for build in (BUILDS if (i + j) % 2 == 0 else BUILDS[::-1]):
                yield dict(task_number=i + 1, task=task, model=model, build=build,
                           first=i * width + 1, last=(i + 1) * width)


def runs(directory, build, model, group):
    index = sorted(group["models"]).index(model) + 1
    return directory / build / f"model-{index}" / "runs"


def common(plan):
    """Only the distributed Skill and executables may change across builds."""
    doc, group = design()
    require(plan["study"] == doc and plan["model"] in group["models"], "Unexpected study")
    calibration = plan["calibration"]
    check_controls(calibration["references"], plan["binaries"])
    require(calibration["providers"] == {m: registered_provider(m, doc) for m in group["models"]},
            "Unexpected upstream")
    expected = planned_slots(plan)
    require(len(expected) == len(plan["slots"]) and all(
        all(slot[key] == value for key, value in item.items())
        for item, slot in zip(expected, plan["slots"])), "Changed assignment")
    fixed = {k: v for k, v in plan.items() if k not in ("model", "skill", "binaries", "calibration")}
    fixed.update(study_limits(plan))
    fixed["calibration"] = {k: v for k, v in calibration.items() if k != "references"}
    return fixed


def verify_pair(left, right):
    require(common(left) == common(right), "Different prompts, routing, SDK or budgets")
    require(all(left["binaries"][k] != right["binaries"][k] for k in ("linux", "mac"))
            and left["skill"] != right["skill"], "Expected two different builds and Skills")
    published = load(STUDY / "plan.json")
    for key in ("binaries", "skill"):
        require(left[key] == published[key], "Wrong baseline " + key)


def invocation(action, directory, build, model, paths, group):
    args = ["bash", str(HERE / "run.sh"), "--robust", action, "--model", model,
            "--out", str(runs(directory, build, model, group))]
    for name, value in {**paths["common"], **paths[build]}.items():
        args.extend(["--" + name, value])
    return args


def fingerprints(directory, group):
    files = [directory / "paths.json", directory / "schedule.csv"]
    for build in BUILDS:
        for model in group["models"]:
            folder = runs(directory, build, model, group)
            files.extend([folder / "plan.json", folder / "upstream.json"])
    return {str(p.relative_to(directory)): sha(p.read_bytes()) for p in files}


def prepare(args):
    doc, group = design()
    directory = args.directory
    directory.mkdir(parents=True, mode=0o700)
    paths = dict(common={k: str(getattr(args, k).resolve()) for k in ("inputs", "root", "sdk")})
    for build in BUILDS:
        files = {k: str(getattr(args, build + "_" + k).resolve()) for k in ("linux", "mac", "skill")}
        paths[build] = files
        controls = [STUDY / "references.jsonl"] if build == "baseline" else args.controls
        for model in sorted(group["models"]):
            command = invocation("prepare", directory, build, model, paths, group)
            subprocess.run([*command, "--study", str(DESIGN), "--controls", *map(str, controls)], check=True)
    save(directory / "paths.json", paths)
    write_table(directory / "schedule.csv", list(schedule(doc, group)))
    plans = []
    for build in BUILDS:
        locations = [runs(directory, build, model, group) for model in sorted(group["models"])]
        pending = []
        for location, _ in aligned_plans(locations):
            pending.extend(progress(location, []))
        write_table(directory / build / "preflight.csv", pending)
        plans.append(load(locations[0] / "plan.json"))
    verify_pair(*plans)
    save(directory / "prepared.json", fingerprints(directory, group))
    count = len(doc["tasks"]) * len(group["models"]) * len(group["conditions"]) * len(BUILDS)
    print(f"{count} pending sessions, nominal USD {count * Decimal(group['slot_budget_usd'])}. No inference.")


def verify_inputs(directory, group, models):
    require(fingerprints(directory, group) == load(directory / "prepared.json"), "Changed preparation files")
    paths = load(directory / "paths.json")
    require(set(paths["common"]) == {"inputs", "root", "sdk"} and
            all(set(paths[b]) == {"linux", "mac", "skill"} for b in BUILDS), "Unexpected input paths")
    for model in models:
        verify_pair(*(load(runs(directory, b, model, group) / "plan.json") for b in BUILDS))
        for build in BUILDS:
            subprocess.run(invocation("verify", directory, build, model, paths, group), check=True)
    return paths


def verify(args):
    _, group = design()
    verify_inputs(args.directory, group, group["models"])


def sample(args):
    doc, group = design()
    directory = args.directory
    require(1 <= args.first_task <= args.last_task <= len(doc["tasks"]), "Invalid task range")
    require(args.model in group["models"], "Unregistered model")
    paths = verify_inputs(directory, group, [args.model])
    for row in schedule(doc, group):
        if row["model"] != args.model or not args.first_task <= row["task_number"] <= args.last_task:
            continue
        print(json.dumps(row), flush=True)
        command = invocation("sample", directory, row["build"], args.model, paths, group)
        command.extend(["--key-file", str(args.key_file), "--first", str(row["first"]), "--last", str(row["last"])])
        if args.resume:
            command.append("--resume")
        subprocess.run(command, check=True)


def read_snapshot(directory):
    check_snapshot(directory)
    plan = load(directory / "plans.json")[0]
    with (directory / "sessions.csv").open(encoding="utf8", newline="") as stream:
        sessions = {(r["model"], r["condition"], r["task"]): r for r in csv.DictReader(stream)}
    return plan, sessions


def metrics(rows):
    passed = [r for r in rows if int(r["extended"])]
    inspected = [r for r in rows if r["used"] != ""]
    return dict(passed=len(passed), spent_usd=sum(Decimal(r["total_usd"]) for r in rows),
                input_tokens=sum(int(r["tokens"]) - int(r["output_tokens"]) for r in rows),
                read_skill=sum(int(r["read_skill"]) for r in rows),
                help_seen=sum(int(r["json_help_events"]) > 0 for r in rows),
                help_bytes=sum(int(r["json_help_bytes"]) for r in rows),
                audited=len(inspected), used=sum(int(r["used"]) for r in inspected),
                budget_stops=sum(r["outcome"] == "budget" for r in rows))


def pair_rows(old, new, doc, group):
    require(old and old.keys() == new.keys(), "Both builds need identical scored tasks")
    selected = {task for _, _, task in old}
    tasks = doc["tasks"][:len(selected)]
    require(set(tasks) == selected, "Expected a complete task prefix")
    summary, details = [], []
    for model in sorted(group["models"]):
        for arm in group["conditions"]:
            keys = [(model, arm, task) for task in tasks]
            a, b = ([sessions[key] for key in keys] for sessions in (old, new))
            delta = [int(y["extended"]) - int(x["extended"]) for x, y in zip(a, b)]
            record = dict(model=model, condition=arm, tasks=len(tasks), gained=delta.count(1), lost=delta.count(-1))
            for build, batch in zip(BUILDS, (a, b)):
                record.update({build + "_" + k: v for k, v in metrics(batch).items()})
            summary.append(record)
            for x, y, d in zip(a, b, delta):
                details.append(dict(model=model, condition=arm, task=x["task"], delta=d,
                                    baseline_passed=x["extended"], candidate_passed=y["extended"],
                                    baseline_usd=x["total_usd"], candidate_usd=y["total_usd"]))
    require(len(details) == len(old), "Unexpected pairs")
    return summary, details


def report(summary, group):
    names = dict(unix="纯 Unix 重复对照", skill="自然提供 Skill", remind="逐轮提醒")
    lines = ["# 同题交付对照", "", "各列按旧版 → 新版排列。每项费用包含失败会话和超支。"
             "纯 Unix 两组都没有安装 afdata，差异用于观察重复采样的波动。", "",
             "| 模型 | 条件 | 严格通过 | 新增通过 | 失去通过 | 总费用（美元） | 输入 token（含缓存） | "
             "读 Skill | 收到 JSON 帮助 | 使用 / 可审计 | 预算停止 |",
             "| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |"]
    for row in summary:
        def pair(field, suffix="", precision=""):
            return " → ".join(format(row[b + "_" + field], precision) + suffix for b in BUILDS)

        usage = " → ".join(f"{row[b + '_used']}/{row[b + '_audited']}" if row[b + "_audited"] else "—"
                           for b in BUILDS)
        values = [group["models"][row["model"]], names[row["condition"]],
                  pair("passed", "/" + str(row["tasks"])), str(row["gained"]), str(row["lost"]),
                  pair("spent_usd", precision=".5f"), pair("input_tokens"), pair("read_skill"),
                  pair("help_seen"), usage, pair("budget_stops")]
        lines.append("| " + " | ".join(values) + " |")
    lines += ["", "每种分配只采一次。旧版和新版同时更换了程序和 Skill，不能将变化单独归因于帮助长度。"
              "只统计 Bash 输出中的完整 JSON 帮助事件。可审计的脚本须在两端都观察到成功的数据操作才记为使用。"
              "阶段结果不推断全量表现，总费用差异不代表同等质量下的节省。", ""]
    return "\n".join(lines)


def compare(args):
    doc, group = design()
    left, old = read_snapshot(args.baseline)
    right, new = read_snapshot(args.candidate)
    verify_pair(left, right)
    summary, details = pair_rows(old, new, doc, group)
    args.directory.mkdir(parents=True, mode=0o700)
    write_table(args.directory / "summary.csv", summary)
    write_table(args.directory / "pairs.csv", details)
    (args.directory / "report-zh.md").write_text(report(summary, group), encoding="utf8")


def main():
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    modes = parser.add_subparsers(required=True)
    for name, action in (("prepare", prepare), ("verify", verify), ("sample", sample), ("compare", compare)):
        command = modes.add_parser(name)
        command.set_defaults(action=action)
        command.add_argument("--directory", required=True, type=Path)
        if name == "prepare":
            for flag in ("sdk", "inputs", "root", "baseline-skill", "baseline-linux", "baseline-mac",
                         "candidate-linux", "candidate-mac"):
                command.add_argument("--" + flag, required=True, type=Path)
            command.add_argument("--candidate-skill", type=Path,
                                 default=HERE.parents[2] / "skills" / "agent-first-data")
            command.add_argument("--controls", required=True, nargs="+", type=Path)
        elif name == "sample":
            command.add_argument("--key-file", type=Path, required=True)
            command.add_argument("--model", required=True)
            command.add_argument("--first-task", type=int, required=True)
            command.add_argument("--last-task", type=int, required=True)
            command.add_argument("--resume", action="store_true")
        elif name == "compare":
            for build in BUILDS:
                command.add_argument("--" + build, type=Path, required=True)
    args = parser.parse_args()
    args.action(args)


if __name__ == "__main__":
    main()
