"""Render the matched monetary comparison without keys, model calls or candidate scripts."""

import argparse
import csv
from decimal import Decimal, ROUND_HALF_UP
import json
from pathlib import Path

DEFAULT_STUDY = Path(__file__).resolve().parents[1] / "portable/agent-cost/study.json"


def percent(ratio, *, signed=False):
    value = (ratio * 100).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
    if not value:
        return "0%"
    sign = "−" if value < 0 else "+" if signed else ""
    return sign + format(abs(value), "f").rstrip("0").rstrip(".") + "%"


def change(current, baseline):
    if not baseline or current is None:
        return "—"
    return percent(current / baseline - 1, signed=True)


def metrics(row):
    count, passes = int(row["scored"]), int(row["passed"])
    spent, lost = Decimal(row["passed_usd"]), Decimal(row["failed_usd"])
    if (not 0 <= passes <= count or not count or not spent.is_finite() or not lost.is_finite()
            or min(spent, lost) < 0 or (not passes and spent)):
        raise ValueError("Inconsistent counts or charges")
    return Decimal(passes) / count, spent / passes if passes else None, spent + lost


def cells(row, baseline=None):
    rate, mean, total = metrics(row)
    if baseline is None:
        price = f"${mean:.5f}" if mean is not None else "—"
        return f"{percent(rate)} ({row['passed']}/{row['scored']})", f"{price} / ${total:.5f}"
    old_rate, old_mean, old_total = metrics(baseline)
    return change(rate, old_rate), f"{change(mean, old_mean)} / {change(total, old_total)}"


def render(rows, labels, *, zh=True):
    """Keep the baseline in original units. Derive every delta before rounding."""
    groups = {}
    counts = set()
    for row in rows:
        counts.add((int(row["scored"]), int(row["planned"])))
        arms = groups.setdefault(row["model"], {})
        if row["condition"] in arms:
            raise ValueError("Duplicate model and condition")
        arms[row["condition"]] = row
    if len(counts) != 1:
        raise ValueError("Expected one common task count")
    scored, planned = counts.pop()
    if not 0 < scored <= planned:
        raise ValueError("Invalid task count")
    names = {"unix": "Unix", "required": "必须使用 afdata" if zh else "afdata required",
             "skill": "Skill", "remind": "逐轮提醒" if zh else "Reminders"}
    arms = next(iter(groups.values())).keys()
    if len(arms) < 2 or "unix" not in arms or not arms <= names.keys() or any(
            group.keys() != arms for group in groups.values()):
        raise ValueError("Inconsistent comparison conditions")
    conditions = [c for c in names if c in arms]
    models = sorted(groups, key=lambda m: labels.get(m, m))
    lines = []
    if scored < planned:
        lines += [f"**阶段结果 · {scored}/{planned} 题，未进入正式排名**" if zh else
                  f"**Interim results · {scored}/{planned} tasks, ineligible for ranking**", ""]
    for relative in (False, True):
        if relative:
            lines += ["## 相对同模型纯 Unix 的变化" if zh else "## Change from Unix within each model", "",
                      "Unix 保留原值。其他列显示相对变化，费用变化为负表示少花。基准为零或缺少均价时用 —。" if zh else
                      "Unix retains its original values. A negative cost change means lower spending. A dash marks an undefined change.", ""]
        else:
            lines += ["## 通过率与费用" if zh else "## Pass rates and costs", "",
                      "费用为成功均价 / 该组实际花费（美元）。均价只算通过的会话，无通过时用 —。实际花费含失败费用，BYOK 上游按回执估算。" if zh else
                      "Costs show mean cost of passing sessions / group spend in USD. A dash means no passes. Spend includes failures and estimated BYOK charges.", ""]
        headings = ["模型" if zh else "Model"]
        for arm in conditions:
            delta = ("变化" if zh else " change") if relative and arm != "unix" else ""
            for field in (("通过率", "费用") if zh else ("pass rate", "cost")):
                headings.append(f"{names[arm]} {field}{delta}")
        lines += ["| " + " | ".join(headings) + " |", "| --- |" + " ---: |" * (len(headings) - 1)]
        for model in models:
            group = groups[model]
            values = [labels.get(model, model).replace("|", "\\|")]
            for arm in conditions:
                values.extend(cells(group[arm], group["unix"] if relative and arm != "unix" else None))
            lines.append("| " + " | ".join(values) + " |")
        lines.append("")
    return "\n".join(lines)


def model_labels(study=None):
    if study is None:
        study = json.loads(DEFAULT_STUDY.read_bytes())
    return {model: label for group in study["cohorts"].values() for model, label in group["models"].items()}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("comparison", type=Path)
    parser.add_argument("--study", type=Path, default=DEFAULT_STUDY)
    parser.add_argument("--language", choices=("zh", "en"), default="zh")
    args = parser.parse_args()
    with args.comparison.open(encoding="utf8", newline="") as f:
        rows = list(csv.DictReader(f))
    print(render(rows, model_labels(json.loads(args.study.read_bytes())), zh=args.language == "zh"), end="")


if __name__ == "__main__":
    main()
