"""Recheck saved Bash submissions and compare native PowerShell assignments."""

from decimal import Decimal
import json
from pathlib import Path
from statistics import median
import subprocess
import sys
import tempfile

import robust
from robust_costs import check_snapshot
from robust_progress import write_table
from robust_results import check_cases, check_controls, clean_results, load, records, require, slim_record
from robust_review import candidates, materialize
from robust_tables import model_labels
from runner_report import rows, spend

HERE = Path(__file__).resolve().parent


def sources(dest, count):
    result = {}
    for root in sorted(dest.glob("model-*")):
        snapshot = root / f"results-{count}"
        require(check_snapshot(snapshot) == count * 2, "Expected a complete paired checkpoint")
        plan = load(root / "runs/plan.json")
        require(not plan["native_pi"]["smoke"] and load(snapshot / "plans.json") == [plan],
                "Expected a registered Linux evaluation")
        result[root] = {int(r["slot"]): r for r in rows(snapshot) if r["dataset"] != "external"}
    require(result, "No Linux submissions")
    return result


def mac_replay(dest, count, out):
    items = sources(dest, count)
    controls = Path(load(dest / "config.json")["controls"])
    executable = controls / "afdata-mac"
    binaries = {s: robust.sha((controls / ("afdata-" + s)).read_bytes()) for s in ("linux", "mac")}
    check_controls([slim_record(r) for s in binaries for r in records(controls / (s + ".jsonl"))], binaries)
    out.mkdir(parents=True, exist_ok=True)
    path = out / "mac.jsonl"
    if not path.exists():
        with tempfile.TemporaryDirectory(dir=out) as work:
            package = Path(work) / "batch"
            pending = [r for root in items for r in candidates(root / "runs", 1, count * 2)]
            materialize(package, pending, True, with_keys=True, audit_all=True)
            tmp = Path(work) / "mac.jsonl"
            with tmp.open("wb") as log:
                subprocess.run([sys.executable, "-I", "-B", HERE.parent / "tart_vm.py", "--afdata", executable,
                                "--reviewed", package / "review.json"], stdout=log, check=True)
            require(len(list(records(tmp))) == len(load(package / "review.json")), "Incomplete macOS output")
            tmp.rename(path)
    verdicts = []
    for root, sessions in items.items():
        plan = load(root / "runs/plan.json")
        require(plan["binaries"]["linux"] == binaries["linux"], "Different build calibration")
        results = clean_results([path], dict(plan, binaries=binaries), sessions, mixed=True)
        indexed = {r["slot"]: r for r in results}
        for slot, session in sessions.items():
            required = session["condition"] == "required"
            result = indexed.pop(slot) if session["script_sha256"] else None
            if result:
                require(result["platform"] == "darwin" and (result["audit"] is not None) == required,
                        "Platform or audit mismatch")
            saved = bool(result and check_cases(result, session, binaries["mac"] if required else None))
            strict = int(saved and session["delivered"] == "1")
            verdicts.append(dict(model=session["model"], task=session["task"], condition=session["condition"],
                slot=slot, script_sha256=session["script_sha256"], linux=int(session["extended"]), mac=strict,
                both=int(strict and session["extended"] == "1"), used=int(bool(result["audit"])) if result and required else None,
                failures=len(result["errors"]) if result else None,
                first_failure=result["errors"][0]["verdict"] if result and result["errors"] else None,
                first_case=result["errors"][0]["case"] if result and result["errors"] else None,
                damage=int(any(e["verdict"] == "damage" for e in result["errors"])) if result else None,
                macos=result["os"] if result else None))
        require(not indexed, "Unexpected macOS submissions")
    write_table(out / "mac.csv", verdicts)
    print("macOS", sum(v["mac"] for v in verdicts), "/", len(verdicts), "passed", flush=True)
    return verdicts


def trace_failures(dest, count, out):
    failed = {}
    for trial in records(out / "mac.jsonl"):
        if trial.get("execution_mode"):
            continue
        for case in trial["cases"]:
            if case["verdict"] != "pass":
                failed[trial["model"], trial["slot"]] = [case["suite"], case["name"]]
                break
    if not failed:
        return
    pending = [r for root in sources(dest, count) for r in candidates(root / "runs", 1, count * 2)]
    with tempfile.TemporaryDirectory(dir=out) as work:
        package = Path(work) / "batch"
        materialize(package, pending, False, with_keys=True)
        manifest = package / "review.json"
        robust.save(manifest, [dict(row, trace_case=failed[row["model"], row["slot"]])
                              for row in load(manifest) if (row["model"], row["slot"]) in failed])
        exe = Path(load(dest / "config.json")["controls"]) / "afdata-mac"
        with (out / "mac-traces.jsonl").open("wb") as log:
            subprocess.run([sys.executable, "-I", "-B", HERE.parent / "tart_vm.py", "--afdata", exe,
                            "--reviewed", manifest], stdout=log, check=True)


def run(cmd):
    dest = cmd.directory.resolve()
    out = dest / "supplements" / str(cmd.tasks)
    mac = mac_replay(dest, cmd.tasks, out)
    if cmd.diagnose_mac:
        trace_failures(dest, cmd.tasks, out)
    if cmd.windows_base:
        import windows_bench
        windows_bench.evaluate(dest, out, cmd)
    report(dest, out, mac)


def comparisons(batch, metric):
    rows = {}
    for row in batch:
        pair = rows.setdefault(row["task"], {})
        arm = row["condition"] == "required"
        require(arm not in pair, "Duplicate treatment")
        pair[arm] = row
    require(all(len(pair) == 2 for pair in rows.values()), "Unpaired results")
    shared = [pair for pair in rows.values() if all(r[metric] for r in pair.values())]
    saved = [name for name, pair in rows.items() if pair[True][metric] and not pair[False][metric]]
    lost = [name for name, pair in rows.items() if pair[False][metric] and not pair[True][metric]]
    return shared, saved, lost


def windows_section(batch, label):
    return shell_section(batch, label, "PowerShell")


def operation_label(row):
    observed = json.loads(row["operations"]) if row["operations"] else []
    if set(observed) == {"list"}:
        return "list（仅列路径）"
    return "、".join(observed) or "—"


def coverage(batch):
    lines = ["", "| 组别 | 预算或超时停止 | 输出截断 | 脚本通过但未交付 | 总费用 ÷ 严格通过 |",
             "|---|---:|---:|---:|---:|"]
    for arm in ("plain", "required"):
        group = [r for r in batch if r["condition"] == arm]
        passed = sum(r["passed"] for r in group)
        cost = f"{sum(r['total_usd'] for r in group) / passed:.6f}" if passed else "—"
        lines.append(f"| {arm} | {sum(r['outcome'] == 'budget' for r in group)} "
                     f"| {sum(r['outcome'] == 'length' for r in group)} "
                     f"| {sum(r['saved'] and not r['delivered'] for r in group)} | {cost} |")
    treated = [r for r in batch if r["condition"] == "required"]
    lines += ["", f"工具组 {sum(r['audited'] for r in treated)}/{len(treated)} 份脚本有独立审计，"
              f"其中 {sum(r['listing_only'] for r in treated)} 份仅列路径。"
              f"{sum(bool(r['help_requests']) for r in treated)} 个会话的命令含有 `--help`。"
              "命令文本只能说明发出了请求。判断操作结果是否真正参与任务，还需结合脚本。"]
    eligible = [r for r in treated if r.get("audit_target_on_write") is not None and r["audit_write_steps"]]
    if eligible:
        covered = sum(r["audit_target_on_write"] for r in eligible)
        writes = sum(r["audit_write_steps"] for r in eligible)
        complete = sum(r["audit_target_on_write"] == r["audit_write_steps"] for r in eligible)
        lines += ["", f"有目标操作定义且观察到需改动步骤的脚本共 {len(eligible)} 份。"
                  f"{covered}/{writes} 个需改动步骤同时满足目标操作成功、文件发生变化和该步通过。"
                  f"其中 {complete}/{len(eligible)} 份脚本的全部已观察需改动步骤都满足这三项。"
                  "独立回放只记录同一步内的现象，无法证明由哪条命令写入。"]
    if "prewrite_requests" in batch[0]:
        lines += ["", "| 首次 Pi `write` 前 | 可观测会话 | 平均回复数 | 平均 token（含缓存） |",
                  "|---|---:|---:|---:|"]
        for arm in ("plain", "required"):
            group = [r for r in batch if r["condition"] == arm]
            observed = [r for r in group if r["prewrite_requests"] is not None]
            n = len(observed)
            replies = f"{sum(r['prewrite_requests'] for r in observed)/n:.1f}" if n else "—"
            tokens = f"{sum(r['prewrite_tokens'] for r in observed)/n:.0f}" if n else "—"
            lines.append(f"| {arm} | {n}/{len(group)} | {replies} | {tokens} |")
        lines += ["", "只计最后一次尝试中，首次调用 `write` 前已完成的回复，排除发出该调用的回复。"
                  "写入对象可能是测试文件。仅用 Shell 写文件的会话不计入均值。"]
    if not any(r["delivered"] and r["used"] for r in treated):
        lines += ["", "**没有正式交付的脚本在审计中使用 afdata，费用差异无法归因于工具。**"]
    return lines


def paired_metrics(shared, shell):
    metrics = [("total_usd", "费用", 6), ("tokens", "含缓存 token", 0), ("output_tokens", "输出 token", 0),
               ("requests", "回复次数", 1), ("seconds", "秒", 1), ("lines", "脚本行数", 1), ("repairs", "修复轮数", 1)]
    if "audited" in shared[0][True]:
        metrics += [("input_tokens", "未缓存输入", 0), ("cached_tokens", "缓存读取", 0),
                    ("cache_write_tokens", "缓存写入", 0), ("reasoning_tokens", "输出中的思考", 0),
                    ("tool_calls", "工具调用", 1), ("script_bytes", "脚本字节", 0)]
    less = [sum(p[arm]["total_usd"] < p[not arm]["total_usd"] for p in shared) for arm in (False, True)]
    lines = [f"共同通过 {len(shared)} 题，对照组更省 {less[0]} 题，工具组更省 {less[1]} 题，"
             f"费用相同 {len(shared) - sum(less)} 题。变化按共同通过题的每题平均计算。", "",
             f"| 指标 | {shell} 均值 | 加 afdata 均值 | 变化 | 对照中位数 | 工具中位数 |",
             "|---|---:|---:|---:|---:|---:|"]
    for key, name, decimals in metrics:
        values = [[Decimal(str(p[arm][key])) for p in shared] for arm in (False, True)]
        a, b = [sum(group) / len(shared) for group in values]
        change = f"{(b/a-1):+.1%}" if a else "—"
        lines.append(f"| {name} | {a:.{decimals}f} | {b:.{decimals}f} | {change} | "
                     f"{median(values[0]):.{decimals}f} | {median(values[1]):.{decimals}f} |")
    return lines


def shell_section(batch, label, shell):
    shared, saved, lost = comparisons(batch, "passed")
    lines = ["### " + label, "",
             "| 组别 | 正式交付 | 保存脚本通过 | 严格通过 | 读 Skill | 执行数据操作 | 使用且通过 | 损坏 | 总费用 |",
             "|---|---:|---:|---:|---:|---:|---:|---:|---:|"]
    for condition, name in (("plain", shell), ("required", shell + " + afdata")):
        group = [s for s in batch if s["condition"] == condition]
        n = len(group)
        used = [r for r in group if r["used"]]
        adoption = (f"{sum(r['read_skill'] for r in group)}/{n} | {len(used)}/{n} | "
                    f"{sum(r['passed'] for r in used)}/{n}" if condition == "required" else "— | — | —")
        lines.append(f"| {name} | {sum(r['delivered'] for r in group)}/{n} | {sum(r['saved'] for r in group)}/{n} "
                     f"| {sum(r['passed'] for r in group)}/{n} | {adoption} | {sum(r['damage'] for r in group)} "
                     f"| {sum(r['total_usd'] for r in group):.6f} |")
    if "audited" in batch[0]:
        lines += coverage(batch)
    if saved or lost:
        lines += [""]
        for arm, tasks in (("afdata", saved), ("纯 " + shell, lost)):
            if tasks:
                lines.append("、".join(tasks) + f" 仅在{arm}组通过。")
        lines.append("")
    else:
        lines += ["", "两组通过的题目相同。", ""]
    if shared:
        lines += paired_metrics(shared, shell)
    lines += ["", "| 题目 | 组别 | 严格通过 | 失败用例 | 费用 | 观测到的成功操作 |",
              "|---|---|---:|---:|---:|---|"]
    for r in batch:
        lines.append(f"| {r['task']} | {r['condition']} | {r['passed']} | {r['failures']} | "
                     f"{r['total_usd']:.6f} | {operation_label(r)} |")
    for r in batch:
        if r["exception"]:
            lines.append(f"\n{r['task']} 提出了无法使用 afdata 的例外，待核实该会话的 answer.txt。")
        if r["first_failure"]:
            lines.append(f"\n{r['task']} 的 {r['condition']} 组首个失败用例为 "
                         f"`{r['first_case']}`，判定为 `{r['first_failure']}`。")
    lines += ["", "各会话费用不高于各档时的严格通过数，分母固定。", "",
              "| 组别 | ≤ $0.01 | ≤ $0.02 | ≤ $0.05 | ≤ $0.10 | 全部严格通过 |", "|---|---:|---:|---:|---:|---:|"]
    for condition in ("plain", "required"):
        group = [s for s in batch if s["condition"] == condition]
        counts = [sum(r["passed"] and r["total_usd"] <= Decimal(limit) for r in group)
                  for limit in ("0.01", "0.02", "0.05", "0.10")]
        counts.append(sum(r["passed"] for r in group))
        lines.append("| " + condition + " | " + " | ".join(f"{v}/{len(group)}" for v in counts) + " |")
    return lines + [""]


def report(dest, out, mac):
    labels = model_labels(load(dest / "run.json")["study"])
    lines = ["# afdata 跨平台补测", "", "## Linux 原提交在 macOS 上的表现", "",
             "macOS 使用断网 Tart 副本，逐字节回放 Linux 题面下生成的 Bash 脚本。"
             "只评估可移植性，不重新采样，不计新增推理费用。外部题不参与此表。", "",
             "| 模型 | 组别 | Linux | macOS | 两端均通过 | macOS 成功执行 afdata | macOS 失败题目 |",
             "|---|---|---:|---:|---:|---:|---|"]
    for model in dict.fromkeys(r["model"] for r in mac):
        batch = [r for r in mac if r["model"] == model]
        for condition in ("unix", "required"):
            group = [r for r in batch if r["condition"] == condition]
            scores = " | ".join(f"{sum(r[k] for r in group)}/{len(group)}" for k in ("linux", "mac", "both"))
            usage = f"{sum(bool(r['used']) for r in group)}/{len(group)}" if condition == "required" else "—"
            failed = "、".join(r["task"] for r in group if not r["mac"]) or "—"
            lines.append(f"| {labels[model]} | {condition} | {scores} | {usage} | {failed} |")
    lines += ["", "[macOS 逐题结果](mac.csv) · [Linux 原报告](../../report-zh.md)", ""]
    work = out / "windows"
    if (work / "trials.json").exists():
        import windows_bench
        batch = windows_bench.summarize(work)
        platform = load(work / "controls.json")["platform"]
        paid, byok = (sum(r[k] for r in batch) for k in ("openrouter_usd", "byok_estimate_usd"))
        lines += ["## Windows PowerShell 独立配对", "",
                  f"Windows 内部版本 {platform['OS']}，PowerShell {platform['PowerShell']}。"
                  "Pi 在隔离的 Linux 工作区编写脚本，公开反馈与隐藏判题均在断网 UTM 副本中执行。"
                  "两组各自生成新脚本，不能与 Bash 回放合并算通过率。", "",
                  f"按回执核算，实扣 ${paid:.6f}，BYOK 估算 ${byok:.6f}，合计 ${paid+byok:.6f}。"
                  "下表费用单位为美元，包含失败和中断尝试。耗时包括等待公开判题。"
                  "执行数据操作按保存的脚本统计，使用且通过还要求正式交付和所有适用检查通过。", ""]
        for model in dict.fromkeys(r["model"] for r in batch):
            lines.extend(windows_section([r for r in batch if r["model"] == model], labels[model]))
        lines += ["[PowerShell 逐题结果](windows.csv)", ""]
    elif work.exists():
        lines += ["Windows 独立采样或判题未完成，尚无可比较结果。", ""]
    lines += ["每题每组一次。严格通过要求在预算内交付并通过原题及适用变体。"
              "独立审计仅统计返回成功的数据操作，不把帮助或版本查询算作使用。"
              "审计无法单独证明返回值参与了最终交付。小样本只用于发现问题。", ""]
    path = out / "report-zh.md"
    with tempfile.NamedTemporaryFile(dir=out, mode="w", encoding="utf8", delete=False) as tmp:
        tmp.write("\n".join(lines))
    Path(tmp.name).replace(path)
    print(path)


def status(dest, write):
    for out in sorted((dest / "supplements").iterdir()):
        if not (out / "mac.jsonl").exists():
            continue
        for runs in sorted(out.glob("windows/model-*/runs")):
            if not (runs / "plan.json").exists():
                continue
            plan = load(runs / "plan.json")
            n = len(list(runs.glob("slot-*/session.json")))
            paid, byok, missing, provisional, receipts = spend(runs)
            print(f"Windows {plan['model']} 已结束 {n}/{len(plan['slots'])}，已核 {receipts} 笔，"
                  f"实扣 {paid:.6f}，BYOK 估算 {byok:.6f}，待核 {missing} 笔（暂计 {provisional:.6f}）。")
        if write:
            report(dest, out, mac_replay(dest, int(out.name), out))
