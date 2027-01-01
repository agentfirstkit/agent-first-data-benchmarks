"""Report coverage and charges including unpaired or interrupted slots offline."""

import csv
from decimal import Decimal
from pathlib import Path
import tempfile

from robust import sha
from robust_costs import charge, check_snapshot
from robust_results import load, records, require
from robust_tables import model_labels


def rows(snapshot):
    with (snapshot / "sessions.csv").open(encoding="utf8", newline="") as stream:
        return list(csv.DictReader(stream))


def gate(batch):
    treatment = [r for r in batch if r["condition"] == "required"]
    require(treatment and len(treatment) * 2 == len(batch), "Incomplete treatment")
    if not any(s["used"] == "1" and s["delivered"] == "1" for s in treatment):
        return "没有交付的脚本成功执行 afdata 数据操作，暂停扩样。费用差异不能归因于 afdata。"
    if any(s["outcome"] != "submitted" for s in batch):
        return "存在未交付会话，暂停扩样。"


def spend(runs):
    credits = estimates = Decimal(0)
    missing = 0
    unsettled = Decimal(0)
    seen = set()
    for path in runs.rglob("slot-*.log"):
        for turn in records(path):
            if "roundTokens" not in turn:
                continue
            identity = turn["responseId"]
            require(identity not in seen, "Duplicate reply")
            seen.add(identity)
            receipt = runs / "receipts" / (sha(identity.encode()) + ".json")
            if not receipt.exists():
                missing += 1
                unsettled += Decimal(str(turn.get("reportedUsd", 0)))
                continue
            row = charge(turn, load(receipt))
            credits += row["openrouter_usd"]
            estimates += row["byok_estimate_usd"]
    return credits, estimates, missing, unsettled, len(seen) - missing


def help_requests(runs, treated):
    # Count the visible request separately from JSON envelopes returned by Bash.
    # A pipeline or loop is one request. Its output may be redirected or truncated.
    help_count = plain_count = 0
    for row in treated:
        folder = runs / f"slot-{int(row['slot']):03d}"
        trace = folder / "portable_afdata.jsonl"
        if not trace.is_file():
            continue
        commands = [e["request"]["command"] for e in records(trace) if e["request"]["op"] == "bash"]
        requests = [c for c in commands if "--help" in c]
        help_count += bool(requests)
        plain_count += any("--output plain" in c or "--output=plain" in c for c in requests)
    return (f"必须使用组有 {help_count}/{len(treated)} 个会话的 Bash 请求包含 --help，"
            f"其中 {plain_count} 个明确请求 plain 输出。下表的 JSON 帮助只计完整返回的 JSON 行。")


def report(dest, write):
    run = load(dest / "run.json")
    labels = model_labels(run["study"])
    title = "离线模拟 · 合成数据，不计费" if run["smoke"] else "Linux 实验 · Unix 与必须使用 afdata"
    output = ["# " + title, "", "结果只覆盖已配齐的题。未实际使用的会话也计入分母。"
              "正确性按原测试判定，执行合规另列。例外理由需要人工核实。费用单位为美元。", ""]
    scope = dest / "scope.json"
    planned = 1 if run["smoke"] else load(scope)["tasks"] if scope.exists() else 41
    bills = []
    for root in sorted(dest.glob("model-*")):
        runs = root / "runs"
        plan = load(runs / "plan.json")
        label = labels[plan["model"]]
        n = len(list(runs.glob("slot-*/session.json")))
        pending = len(list(runs.glob("slot-*/pending.json")))
        outstanding = len(list(runs.glob("slot-*.log"))) - n
        paid, byok, missing, provisional, receipts = spend(runs)
        bills.append((paid, byok))
        route = runs / "endpoint.json"
        provider = load(route)["provider_name"] if route.exists() else "离线模拟" if run["smoke"] else "待核"
        status = (f"{label} 已结束 {n}/{planned * 2}，进行中或中断 {outstanding}，"
                  f"{provider} 已核 {receipts} 笔，实扣 {paid:.6f}，BYOK 估算 {byok:.6f}，待核回执 {missing}（暂计 {provisional:.6f}），在途或未决 {pending}")
        print(status, flush=True)
        output.extend(["## " + label, "", status, ""])
        if not write:
            continue
        snapshots = sorted(root.glob("results-*"), key=lambda p: int(p.name.split("-")[-1]))
        if not snapshots:
            output.extend(["暂无完整判题快照。", ""])
            continue
        snap = snapshots[-1]
        check_snapshot(snap)
        batch = rows(snap)
        treated = [r for r in batch if r["condition"] == "required"]
        used = [r for r in treated if r["used"] == "1" and r["delivered"] == "1"]
        ok = [r for r in used if r["extended"] == "1"]
        msg = f"必须使用组实际交付并使用 {len(used)}/{len(treated)}，其中严格通过 {len(ok)} 题。"
        msg += gate(batch) or ""
        if len(ok) == len(treated) and all(r["extended"] == "1" for r in batch):
            def sums(field):
                return [sum(Decimal(r[field]) for r in batch if r["condition"] == arm)
                        for arm in ("unix", "required")]

            left, right = sums("lines")
            before, after = sums("seconds")
            source, target = sums("tokens")
            msg += (f" 同题脚本总行数从 {left} 降至 {right}。" if left > right else
                    f" 同题脚本总行数为 Unix {left}，afdata {right}。")
            msg += (f" 会话耗时合计分别为 {before:.1f} 秒和 {after:.1f} 秒，"
                    f"含缓存 token 分别为 {source:,} 和 {target:,}。")
        print(msg)
        output.extend([msg, "", "| 题目 | Unix 严格 | 必须使用组严格 | 读 Skill | 成功执行 | 合规并通过 | Unix 费用 | 必须使用组费用 |",
                       "|---|---:|---:|---:|---:|---:|---:|---:|"])
        control = {r["task"]: r for r in batch if r["condition"] == "unix"}
        exceptions = []
        for row in treated:
            task = row["task"]
            usage = row["used"] or "未审计"
            output.append(f"| {task} | {control[task]['extended']} | {row['extended']} | "
                          f"{row['read_skill']} | {usage} | {int(row in ok)} | "
                          f"{Decimal(control[task]['total_usd']):.6f} | {Decimal(row['total_usd']):.6f} |")
            if row["used"] != "1":
                info = load(runs / f"slot-{int(row['slot']):03d}" / "session.json")
                reviews = info["reviews"]
                reason = reviews[-1].get("exception") if reviews else None
                if reason:
                    exceptions.append(f"- {task} 的例外理由待复核，见该会话的 answer.txt。")
                else:
                    exceptions.append(f"- {task} 没有合规执行证据，也没有例外说明。")
        relative = snap.relative_to(dest).as_posix()
        detail = (snap / "standard-zh.md").read_text(encoding="utf8").split(" 题\n", 1)[-1]
        output += ["", *exceptions, help_requests(runs, treated), "",
                   f"[逐会话明细]({relative}/sessions.csv) · [完整进度]({relative}/progress.csv)",
                   "", detail.replace("| 见帮助 |", "| 见 JSON 帮助 |")]
    if write:
        output += ["", f"已核费用合计 {sum(a + b for a, b in bills):.6f} 美元，含 BYOK 估算。"
                   "执行审计记录退出成功的数据操作，不能单独证明结果参与了最终输出。", ""]
        path = dest / "report-zh.md"
        with tempfile.NamedTemporaryFile(dir=dest, mode="w", encoding="utf8", delete=False) as tmp:
            tmp.write("\n".join(output))
        Path(tmp.name).replace(path)
        print(path, flush=True)
