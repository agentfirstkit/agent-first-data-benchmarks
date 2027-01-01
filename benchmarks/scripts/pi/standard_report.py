"""Paired outcomes, delivery failures and costs from a single registered checkpoint."""

from decimal import Decimal
from statistics import median

from robust_tables import percent

ARMS = ("unix", "skill")
BANDS = ("0.01", "0.02", "0.05", "0.10")
EFFICIENCY = (
    ("input", "未缓存输入"), ("cached", "缓存读取"), ("cacheWrite", "缓存写入"),
    ("output", "输出含思考"), ("reasoning_tokens", "其中思考"), ("turns", "模型回复"),
    ("tools", "工具调用"), ("seconds", "秒"), ("lines", "脚本行数"), ("bytes", "脚本字节"),
    ("repairs", "公开修复"), ("json_help_events", "JSON 帮助次数"), ("json_help_bytes", "帮助字节"),
)


def money(total, n=1):
    return f"${total / n:.6f}" if n else "—"


def total(rows, key):
    return sum((Decimal(str(r[key])) for r in rows), Decimal(0))


def names(tasks):
    return "、".join(sorted(tasks)) or "—"


def table(lines, headings, rows):
    def line(items):
        return "| " + " | ".join(map(str, items)) + " |"
    lines.extend((line(headings), line(["---"] + ["---:"] * (len(headings) - 1))))
    lines.extend(line(row) for row in rows)
    lines.append("")


def limited(row):
    return not int(row["delivered"]) and row["outcome"] in ("budget", "length")


def observed(rows, key):
    values = [int(r[key]) for r in rows if r[key] not in ("", None)]
    return f"{sum(values)}/{len(values)}" if values else "—"


def standard_report(sessions, labels, planned, arms=ARMS):
    treatment = "必须使用 afdata 组" if "required" in arms else "Skill"
    lines = ["# afdata 同题比较", "", "只统计各模型两组都已判完的题。未配齐时仅作进度。"
             "保存稿按相同测试检查，严格通过还要求正式交付。费用单位为美元。", ""]
    for model in sorted({r["model"] for r in sessions}):
        index = {arm: {r["task"]: r for r in sessions if r["model"] == model and r["condition"] == arm}
                 for arm in arms}
        unix, skill = index.values()
        if not unix or unix.keys() != skill.keys():
            raise ValueError("Expected matched Unix and Skill tasks")
        count = len(unix)
        base, selected = ({t for t, r in group.items() if int(r["extended"])} for group in index.values())
        common = sorted(base & selected)
        lines.extend([f"## {labels.get(model, model)} · {count}/{planned} 题", ""])
        summary, bands, adoption, breakdown, paired, stops = [], [], [], [], [], []
        for arm, group in index.items():
            rows = list(group.values())
            matched = [group[t] for t in common]
            paired.append(matched)
            passed = [r for r in rows if int(r["extended"])]
            spent = total(rows, "total_usd")
            ok, delivered = len(passed), int(total(rows, "delivered"))
            stopped = [r for r in rows if limited(r)]
            for r in stopped:
                stops.append(f'{arm} {r["task"]} ({r["limit"] or r["outcome"]})')
            summary.append([arm, f"{delivered}/{count}", f"{ok}/{count} ({percent(Decimal(ok) / count)})",
                            f'{int(total(rows, "saved_extended"))}/{count}', len(stopped), delivered - ok,
                            observed(rows, "damage"), money(spent), money(spent, ok),
                            f'{len(common)} 题 {money(total(matched, "total_usd"), len(common))}'])
            breakdown.append([arm, money(total(rows, "openrouter_usd")), money(total(rows, "byok_estimate_usd")),
                              int(total(rows, "interrupted_attempts")), money(total(matched, "total_usd"))])
            bands.append([arm, *(sum(Decimal(r["total_usd"]) <= Decimal(cut) for r in passed)
                                 for cut in BANDS), ok])
            events = int(total(rows, "json_help_events"))
            paths = int(total(rows, "json_help_paths"))
            before = [int(r["interactions_before_json_result"]) for r in rows
                      if r["interactions_before_json_result"] not in (None, "")]
            adoption.append([arm, observed(rows, "read_skill"),
                             f'{sum(int(r["json_help_events"]) > 0 for r in rows)}/{count}',
                             observed(rows, "used") if arm != "unix" else "—", events, paths, events - paths,
                             int(total(rows, "json_help_navigation")),
                             f"{median(before):g} ({len(before)})" if before else "—"])
        table(lines, ["组", "交付", "严格通过", "保存稿通过", "触限未交付", "交付后失败",
                      "损坏/可判", "全组费用", "费用/严格通过", "共同通过均价"], summary)
        net = len(selected) - len(base)
        lines += [f"净增 {net:+d} 题，变化 {100 * net / count:+.2f} 个百分点。", "",
                  f"- 新增通过 {names(selected - base)}", f"- 失去通过 {names(base - selected)}",
                  f"- 共同通过 {names(common)}", f"- 共同失败 {names(unix.keys() - base - selected)}",
                  f"- 触限未交付 {names(stops)}", ""]
        table(lines, ["组", "实扣", "BYOK 估算", "中断尝试", "共同通过费用"], breakdown)
        left, right = paired
        cost = total(left, "total_usd")
        saving = percent(1 - total(right, "total_usd") / cost, signed=True) if cost else "—"
        cheaper = [sum(Decimal(a["total_usd"]) < Decimal(b["total_usd"]) for a, b in zip(x, y))
                   for x, y in ((left, right), (right, left))]
        lines += [f"共同通过 {len(common)} 题，{treatment} 节省比例 {saving}。Unix 更省 {cheaper[0]} 题，"
                  f"{treatment} 更省 {cheaper[1]} 题。", ""]
        if common:
            efficiency = []
            for key, label in EFFICIENCY:
                a, b = (median(Decimal(str(row[key])) for row in group) for group in paired)
                delta = median(Decimal(str(y[key])) - Decimal(str(x[key])) for x, y in zip(left, right))
                efficiency.append([label, f"{a:.2f}", f"{b:.2f}", f"{delta:+.2f}"])
            table(lines, ["共同通过题", "Unix 中位数", f"{treatment} 中位数", "同题差值中位数"], efficiency)
        table(lines, ["组", "读 Skill", "见帮助", "实际使用/可审计", "帮助", "不同入口合计",
                      "重复", "导航", "首个结果前交互中位数 (样本数)"], adoption)
        table(lines, ["组", *(f"≤ ${x}" for x in BANDS), "全部严格通过"], bands)
    evidence = ("本实验只在 Linux 回放。外部题不判损坏。" if "required" in arms else
                "损坏和实际使用只统计有跨平台判题的脚本。")
    lines += ["费用档在同一批题上按未舍入金额统计。实扣与 BYOK 估算均含中断尝试。"
              "模型交互取最终会话，思考 token 取账单，含中断尝试。", "",
              evidence + "帮助计 Linux 返回的完整 JSON 帮助行，"
              "入口按会话去重后求和。首次结果只观察带 code 的非帮助 JSON 结果，"
              "可能来自其他程序，也会漏掉静默、原始和重定向输出，不能代替执行审计。", ""]
    return "\n".join(lines)
