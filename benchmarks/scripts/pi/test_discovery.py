"""Offline checks for the Pi controller and paired scoring. No SDK, key or VM."""

from contextlib import redirect_stdout
import csv
from decimal import Decimal
import io
import json
from pathlib import Path
import sys
import tempfile
from types import SimpleNamespace
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))
from discovery import (
    digest, incomplete, joint_rows, paired_document_events, report, session, verify_plan, write_rows,
)
from pilot import install_skill, inventory, reminder_config, SPECIFIC_DESCRIPTION, system_guidance
from measure import UNIX, WITH_CLI, check, followup, pairs, totals
from profiles import REQUESTED
import public_results
import paired_builds
import robust
import robust_costs
import robust_progress
import robust_results
import robust_tables
from robust_review import aligned_plans, ready
import terminal_results
from robust_cases import TASKS, json_layout, variants
from study import FOLLOWUP, PLAN, STUDY, table


def slot(model, outcome="submitted", task="stop_capture"):
    return dict(model=model, task=task, arm="skill_prompt", repetition=1,
                outcome=outcome, script_sha256="file" if outcome != "length" else "",
                inventory_position="", first_skill_read="", lines=1, tool_starts=2,
                agent_seconds=3, total_tokens=4, token_limit=1200000, continue_on_length=True)


def scores(row):
    return [dict(row, platform=os_name, passed=2, cases=2, required_writes=1, audit_target_on_write=1)
            for os_name in ("linux", "darwin")]


class DiscoveryTests(unittest.TestCase):
    def test_build_comparison_alternates_fresh_controls_and_pins_from_slot_one(self):
        doc, group = paired_builds.design()
        self.assertEqual(doc["tasks"], robust_results.load(paired_builds.DESIGN.parent.parent /
                         "agent-cost" / "study.json")["tasks"])
        self.assertEqual({m: robust.registered_provider(m) for m in group["models"]},
                         {"deepseek/deepseek-v4.1-flash-1214": "deepseek", "openai/gpt-6-luna": "openai"})
        blocks = list(paired_builds.schedule(doc, group))
        self.assertEqual([r["build"] for r in blocks[:8]],
                         ["baseline", "candidate", "candidate", "baseline",
                          "candidate", "baseline", "baseline", "candidate"])
        for build in paired_builds.BUILDS:
            for model in group["models"]:
                selected = [r for r in blocks if r["model"] == model and r["build"] == build]
                self.assertEqual([r["task"] for r in selected], doc["tasks"])
                self.assertEqual([n for r in selected for n in range(r["first"], r["last"] + 1)],
                                 list(range(1, 124)))
        self.assertEqual(sum(r["last"] - r["first"] + 1 for r in blocks)
                         * Decimal(group["slot_budget_usd"]), Decimal("9.84"))

    def test_reference_coverage_and_json_help_observations(self):
        files = robust_results.STUDY
        binaries = robust_results.load(files / "plan.json")["binaries"]
        refs = list(robust_results.records(files / "references.jsonl"))
        robust_results.check_controls(refs, binaries)
        for rows in (refs[:-1], refs + refs[:1], [dict(refs[0], binary_sha256="wrong"), *refs[1:]]):
            with self.assertRaises(ValueError):
                robust_results.check_controls(rows, binaries)
        output = json.dumps(dict(kind="result", result=dict(code="help", help=dict(command_path="afdata raw",
                                                                                subcommands=["afdata raw value"]))))
        def event(op, text):
            return dict(request=dict(op=op, command="afdata raw --help"),
                        reply=dict(result=dict(Linux=dict(text=text))))
        trace = [event("read", output), event("bash", "no result"), event("bash", output[:-1]),
                 event("bash", output.replace("afdata", "other")), event("bash", output + "\n" + output)]
        self.assertEqual(robust_results.help_observations(trace),
                         dict(json_help_events=2, json_help_bytes=len(output.encode()) * 2,
                              json_help_paths=1, json_help_navigation=2, interactions_before_json_result=None))
        trace.append(event("bash", json.dumps(dict(kind="result", result=dict(code="document")))))
        self.assertEqual(robust_results.help_observations(trace)["interactions_before_json_result"], 5)

    def test_paired_snapshot_keeps_regressions_and_rejects_misalignment(self):
        doc, group = paired_builds.design()
        reference = robust_results.load(robust_results.STUDY / "plan.json")
        refs = list(robust_results.records(robust_results.STUDY / "references.jsonl"))
        prompts = {(r["task"], r["condition"]): r for r in reference["slots"]}
        slots = [dict(prompts[r["task"], r["condition"]], **r)
                 for r in robust.plan(doc["tasks"], group["conditions"])]
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            for build in paired_builds.BUILDS:
                out = root / build
                out.mkdir()
                hashes = reference["binaries"] if build == "baseline" else {"linux": "a", "mac": "b"}
                skills = reference["skill"] if build == "baseline" else {"SKILL.md": "changed"}
                evidence = dict(references=[dict(r, binary_sha256=hashes[robust_results.PLATFORMS[r["platform"]]])
                                            for r in refs],
                                providers={m: robust.registered_provider(m) for m in group["models"]},
                                pi="1.12.0", sdk_lock_sha256="same")
                plans = [dict(reference, slots=slots, study=doc, model=m, binaries=hashes, skill=skills,
                              calibration=evidence, slot_budget_usd=group["slot_budget_usd"], repairs=None)
                         for m in group["models"]]
                robust.save(out / "plans.json", plans)
                rows, sessions = [], []
                for plan in plans:
                    for slot in slots:
                        row = dict(slot, model=plan["model"], status="pending")
                        rows.append(row)
                        if slot["slot"] > 6:
                            continue
                        passed = int((slot["slot"] <= 3) == (build == "baseline"))
                        row.update(status="scored", extended=passed, delivered=1, original_total=1,
                                   original_passed=passed, read_skill=0, used=None, json_help_bytes=0,
                                   json_help_events=0, outcome="submitted", tokens=80)
                        for suite in ("layout", "root", "diagnostic", "keys"):
                            row[suite + "_total"] = row[suite + "_passed"] = 0
                        sessions.append(dict(row, openrouter_usd=Decimal("0.001"), byok_estimate_usd=0,
                                             total_usd=Decimal("0.001"), output_tokens=20))
                robust_progress.write_table(out / "progress.csv", rows)
                robust_progress.write_table(out / "sessions.csv", sessions)
                robust_costs.write_budget(out, sessions, plans[0])
            args = SimpleNamespace(baseline=root / "baseline", candidate=root / "candidate",
                                   directory=root / "comparison")
            paired_builds.compare(args)
            summary = table(args.directory / "summary.csv")
            self.assertEqual(len(summary), 6)
            self.assertEqual(len(table(args.directory / "pairs.csv")), 12)
            self.assertTrue(all(r["gained"] == r["lost"] == "1" and r["candidate_input_tokens"] == "120"
                                for r in summary))
            first, before = paired_builds.read_snapshot(args.baseline)
            second, after = paired_builds.read_snapshot(args.candidate)
            with self.assertRaisesRegex(ValueError, "Different prompts"):
                paired_builds.verify_pair(first, dict(second, guidance="wrong"))
            after.pop(next(iter(after)))
            with self.assertRaisesRegex(ValueError, "identical scored"):
                paired_builds.pair_rows(before, after, doc, group)

    def test_registered_cohorts_use_all_tasks_and_their_own_conditions(self):
        design = robust_results.load(robust_results.STUDY.parent / "agent-cost" / "study.json")
        reference = robust_results.load(robust_results.STUDY / "plan.json")
        by_pair = {(r["task"], r["condition"]): r for r in reference["slots"]}
        self.assertEqual(len(design["tasks"]), 41)
        for name, size, arms, price in (("main", 6, robust.CONDITIONS, "0.02"),
                                       ("supplement", 3, ("unix", "skill"), "0.20")):
            group = design["cohorts"][name]
            self.assertEqual(len(group["models"]), size)
            slots = list(robust.plan(design["tasks"], arms))
            for i, row in enumerate(slots, 1):
                self.assertEqual(row["slot"], i)
                row.update({k: v for k, v in by_pair[row["task"], row["condition"]].items() if k != "slot"})
            for model in group["models"]:
                frozen = dict(reference, study=design, model=model, slots=slots, slot_budget_usd=price, repairs=None)
                self.assertEqual(robust.conditions_for(frozen), arms)
                self.assertEqual(robust.funding(frozen), (price, 41))
                self.assertEqual(len(robust.planned_slots(frozen)), 41 * len(arms))
            with tempfile.TemporaryDirectory() as tmp:
                folder = Path(tmp) / "runs"
                folder.mkdir()
                robust.save(folder / "plan.json", frozen)
                pending = robust_progress.progress(folder, [])
                self.assertEqual(len(pending), 41 * len(arms))
                for task in design["tasks"]:
                    self.assertCountEqual([r["condition"] for r in pending if r["task"] == task], arms)
                # Slots are local to this design. A former external slot may now be portable.
                slot = next(s for s in slots if s["dataset"] != "external"
                            and reference["slots"][s["slot"] - 1]["dataset"] == "external")
                record = dict(slot, model=model, outcome="submitted", script_sha256=robust.sha(b"exit 0"))
                root = folder / ("slot-%03d" % slot["slot"])
                root.mkdir()
                robust.save(root / "session.json", record)
                (root / "solution.sh").write_bytes(b"exit 0")
                batch = list(ready([folder], [], 1, len(slots)))
                self.assertEqual([(r[0], r[1]) for r in batch], [(slot["slot"], slot["task"])])
            with self.assertRaises(ValueError):
                robust.funding(dict(frozen, slots=slots[:10 * len(arms)]))
            with self.assertRaises(ValueError):
                robust.funding(dict(frozen, slot_budget_usd="0.50"))

    def test_registered_providers(self):
        design = robust_results.load(robust_results.STUDY.parent / "agent-cost" / "study.json")
        for group in design["cohorts"].values():
            for model in group["models"]:
                self.assertTrue(robust.registered_provider(model))
        with self.assertRaises(ValueError):
            robust.registered_provider("unregistered")

    def test_study_can_mix_a_pinned_route_and_an_explicit_automatic_route(self):
        original, group = paired_builds.design()
        first, second = sorted(group["models"])
        routes = {first: None, second: robust.registered_provider(second)}
        study = dict(original, providers=routes)
        for model in group["models"]:
            self.assertEqual(robust.cohort(study, model), group)
            self.assertEqual(robust.registered_provider(model, study), routes[model])
            self.assertIsNotNone(robust.registered_provider(model, original))
        for invalid in (None, {}, {first: None}, dict(routes, extra=None),
                        {first: "", second: None}, {first: False, second: None}):
            with self.assertRaises(ValueError):
                robust.cohort(dict(study, providers=invalid), second)
        with self.assertRaises(ValueError):
            robust.registered_provider("unregistered", study)

        reference = robust_results.load(robust_results.STUDY / "plan.json")
        source = {(r["task"], r["condition"]): r for r in reference["slots"]}
        slots = [dict(source[r["task"], r["condition"]], **r)
                 for r in robust.plan(study["tasks"], group["conditions"])]
        evidence = dict(providers=routes, references=list(robust_results.records(
            robust_results.STUDY / "references.jsonl")))
        frozen = dict(reference, model=first, study=study, slots=slots, calibration=evidence,
                      repairs=None, slot_budget_usd=group["slot_budget_usd"])
        with tempfile.TemporaryDirectory() as work:
            folder = Path(work) / "runs"
            folder.mkdir()
            robust.save(folder / "plan.json", frozen)
            policy = dict(model=first, provider=None, first=1)
            robust.save(folder / "upstream.json", policy)
            self.assertEqual(len(robust_progress.progress(folder, [])), 123)
            for wrong in (dict(policy, provider="pinned"), dict(policy, first=2),
                          dict(first=1, model=first)):
                robust.save(folder / "upstream.json", wrong)
                with self.assertRaisesRegex(ValueError, "provider policy"):
                    robust_progress.progress(folder, [])

    def test_registered_study_rejects_inconsistent_inputs(self):
        design = robust_results.load(robust_results.STUDY.parent / "agent-cost" / "study.json")
        group = design["cohorts"]["supplement"]
        model = next(iter(group["models"]))
        for invalid in (dict(design, tasks=design["tasks"][:-1]),
                        dict(design, tasks=design["tasks"] + design["tasks"][:1]),
                        dict(design, cohorts=dict(design["cohorts"], duplicate=group))):
            with self.assertRaises(ValueError):
                robust.cohort(invalid, model)
        for changed in (dict(conditions=["unix", "unix"]), dict(conditions=["skill", "remind"]),
                        dict(conditions=["unix", "missing"]), dict(slot_budget_usd="NaN")):
            with self.assertRaises(ValueError):
                robust.cohort(dict(design, cohorts={"test": dict(group, **changed)}), model)
        with self.assertRaises(ValueError):
            robust.cohort(design, "unregistered")

    def test_two_conditions_do_not_require_reminders_or_rank_partial_results(self):
        arms = ("unix", "skill")
        rows = [dict(task=i, model="m", condition=arm, extended=int(i < passed), total_usd=Decimal("0.10"))
                for i in range(41) for arm, passed in zip(arms, (36, 37))]
        self.assertEqual(list(robust_costs.matched(rows, ["m"])), [])
        self.assertEqual(len(list(robust_costs.matched(rows[:-1], ["m"], arms))), 80)
        preview = list(robust_costs.compare(rows[:20], 41, arms))
        self.assertEqual([(r["scored"], r["planned"], r["qualified"]) for r in preview],
                         [(10, 41, False), (10, 41, False)])
        report = robust_tables.render(preview, {})
        self.assertIn("10/41", report)
        self.assertIn("100% (10/10) | $0.10000 / $1.00000 | 0% | 0% / 0%", report)
        self.assertNotIn("提醒", report)
        unix, skill = robust_costs.compare(rows, 41, arms)
        self.assertFalse(unix["qualified"])
        self.assertTrue(skill["qualified"])
        self.assertEqual(skill["common_passed"], 36)
        self.assertEqual(skill["passed_usd"] + skill["failed_usd"], Decimal("4.10"))
        self.assertEqual(skill["mean_passed_usd"], Decimal("0.10"))

    def test_cost_tables_keep_base_values_and_handle_undefined_changes(self):
        base = dict(model="m", planned=4, scored=4, condition="unix", passed=0,
                    passed_usd="0", failed_usd="1")
        arm = dict(base, condition="skill", passed=2, passed_usd="1", failed_usd="0.5")
        table = robust_tables.render([arm, base], {}, zh=False)
        self.assertIn("0% (0/4) | — / $1.00000 | 50% (2/4) | $0.50000 / $1.50000", table)
        self.assertIn("0% (0/4) | — / $1.00000 | — | — / +50%", table)
        self.assertEqual(table.count("## "), 2)
        for invalid in ([base], [base, arm, arm], [base, dict(arm, scored=3)],
                        [base, dict(arm, passed=5)], [base, dict(arm, model="other")]):
            with self.assertRaises(ValueError):
                robust_tables.render(invalid, {})

    def test_standard_checkpoint_separates_drafts_damage_and_exact_cost_bands(self):
        study = robust_results.load(robust_results.STUDY.parent / "standard" / "study.json")
        self.assertEqual(set(study["tasks"]), set(robust_results.load(robust_tables.DEFAULT_STUDY)["tasks"]))
        group, = study["cohorts"].values()
        self.assertEqual(group["conditions"], ["unix", "skill"])
        self.assertEqual(group["slot_budget_usd"], "0.20")
        slots = list(robust.plan(study["tasks"], group["conditions"]))
        plans, progress, sessions = [], [], []
        for model in group["models"]:
            self.assertTrue(robust.registered_provider(model, study))
            plans.append(dict(study=study, model=model, slots=slots, slot_budget_usd="0.20", repairs=None))
            for slot in slots:
                row = dict(slot, model=model, status="pending")
                progress.append(row)
                if slot["slot"] > 6:
                    continue
                draft = slot["slot"] == 3
                failed = slot["slot"] == 6
                info = dict(slot, read_skill=True, outcome="budget" if draft else "submitted",
                            limit="usd" if draft else None, reviews=[], observed_versions=1,
                            tools={"bash": 3}, bytes=100, lines=5, tokens=80, turns=2, seconds=1.5,
                            input=50, output=20, cached=10, cacheWrite=0, reminders=0,
                            script_sha256="hash", **robust_results.help_observations([]))
                systems = {os: {"original": {"a": "pass"}, "keys": {"a": "damage" if failed else "pass"}}
                           for os in ("linux", "mac")}
                row.update(robust_results.score(info, systems, not draft, 0), status="scored")
                price = Decimal("0.02000000001" if slot["slot"] == 2 else "0.02")
                sessions.append(dict(row, openrouter_usd=price, byok_estimate_usd=0, total_usd=price,
                                     interrupted_attempts=0, reasoning_tokens=2))
        with tempfile.TemporaryDirectory() as work:
            out = Path(work)
            robust.save(out / "plans.json", plans)
            robust_progress.write_table(out / "progress.csv", progress)
            robust_progress.write_table(out / "sessions.csv", sessions)
            robust_costs.write_budget(out, sessions, plans[0])
            self.assertEqual(robust_costs.check_snapshot(out), len(sessions))
            report = (out / "standard-zh.md").read_text()
            self.assertIn("| skill | 2/3 | 1/3 (33.33%) | 2/3 | 1 | 1 | 1/3 |", report)
            self.assertIn("| skill | 0 | 0 | 1 | 1 | 1 |", report)
            self.assertIn("skill replace (usd)", report)
            self.assertIn("共同通过 1 题", report)
            self.assertIn("失去通过 csv_report、replace", report)
            self.assertIn("共同通过 0 题", robust_costs.standard_report(
                [dict(r, extended=0) for r in sessions], {}, 41))
            (out / "standard-zh.md").unlink()
            with self.assertRaisesRegex(ValueError, "Stale"):
                robust_costs.check_snapshot(out)

    def test_registered_checkpoint_is_verifiable_without_raw_logs(self):
        design = robust_results.load(robust_tables.DEFAULT_STUDY)
        for group in design["cohorts"].values():
            arms = group["conditions"]
            slots = list(robust.plan(design["tasks"], arms))
            plans = [dict(study=design, model=model, slots=slots, slot_budget_usd=group["slot_budget_usd"],
                          repairs=None) for model in group["models"]]
            for count in (10, len(design["tasks"])):
                with self.subTest(arms=arms, count=count), tempfile.TemporaryDirectory() as work:
                    out = Path(work)
                    robust.save(out / "plans.json", plans)
                    progress, sessions = [], []
                    for plan in plans:
                        for slot in slots:
                            row = dict(slot, model=plan["model"], status="pending")
                            progress.append(row)
                            if slot["slot"] <= count * len(arms):
                                passed = int(slot["slot"] % 4 != 0)
                                row.update(status="scored", delivered=1, extended=passed, original_total=1,
                                           original_passed=passed)
                                for suite in ("layout", "root", "diagnostic", "keys"):
                                    row[suite + "_passed"] = row[suite + "_total"] = 0
                                sessions.append(dict(row, openrouter_usd=Decimal("0.001000000006"),
                                                     byok_estimate_usd=Decimal("0.002000000006"),
                                                     total_usd=Decimal("0.003000000012")))
                    robust_progress.write_table(out / "progress.csv", progress)
                    robust_progress.write_table(out / "sessions.csv", sessions)
                    robust_costs.write_budget(out, sessions, plans[0])
                    self.assertEqual(robust_costs.check_snapshot(out), len(sessions))
                    (out / "tables.md").write_text("stale")
                    with self.assertRaisesRegex(ValueError, "Stale"):
                        robust_costs.check_snapshot(out)
                    robust_progress.write_table(out / "sessions.csv", sessions[1:])
                    with self.assertRaisesRegex(ValueError, "Incomplete matched sessions"):
                        robust_costs.check_snapshot(out)

    def test_monetary_trials_keep_complete_triples_and_no_repair_count(self):
        self.assertEqual(robust.funding(None, "0.02", 10), ("0.02", 10))
        frozen = dict(slot_budget_usd="0.02", repairs=None, slots=list(robust.plan())[:30])
        self.assertEqual(robust.funding(frozen), ("0.02", 10))
        for amount, count in (("0", 10), ("-1", 10), ("NaN", 10), ("Infinity", 10),
                              (None, 10), ("0.02", 0), ("0.02", 42)):
            with self.assertRaises(ValueError):
                robust.funding(None, amount, count)
        with self.assertRaises(ValueError):
            robust.funding(frozen, "0.30")
        with self.assertRaises(ValueError):
            robust.funding(dict(frozen, slots=frozen["slots"][:-1]))
        for prompt in (robust.INSTRUCTIONS, robust.EXTERNAL_SCRIPT):
            self.assertIn("budget", robust.funded_prompt(prompt))
            self.assertNotIn("ten repair", robust.funded_prompt(prompt))

    def test_receipts_stop_at_limit_and_recover_past_spend(self):
        def read(identity, turn):
            return dict(total_usd=Decimal(turn["price"]))

        def event(identity, price):
            return dict(responseId=identity, price=price, roundTokens=2)

        meter = robust_costs.Spend("0.02", 3, read)
        self.assertFalse(meter.add(event("a", "0.012"))["exhausted"])
        exact = meter.add(event("b", "0.008"))
        self.assertTrue(exact["exhausted"])
        self.assertFalse(exact["over"])
        with self.assertRaises(ValueError):
            meter.add(event("a", "0.01"))
        with self.assertRaises(ValueError):
            meter.add(dict(roundTokens=1))
        with tempfile.TemporaryDirectory() as work:
            root = Path(work)
            old = root / "interrupted" / "first"
            old.mkdir(parents=True)
            (old / "slot-002.log").write_text(json.dumps(event("c", "0.011")))
            (root / "slot-001.log").write_text(json.dumps(event("d", "0.044")))
            resumed = robust_costs.Spend("0.02", 3, read)
            resumed.restore(root, 2)
            self.assertEqual(resumed.session, Decimal("0.011"))
            self.assertFalse(resumed.status()["exhausted"])
            result = resumed.add(event("e", "0.006"))
            self.assertEqual(result["model_usd"], "0.061")
            self.assertTrue(result["over"])
            self.assertTrue(result["exhausted"])
            with self.assertRaises(ValueError):
                robust_costs.receipt_reader(root, None)("missing", event("f", "0"))

    def test_pass_cost_excludes_waste_even_below_quality_threshold(self):
        rows = [dict(model="m", task=i, condition=arm, extended=int(i < count),
                     total_usd=Decimal("0.01" if i < count else "0.03"))
                for arm, count in zip(robust.CONDITIONS, [0, 8, 9]) for i in range(10)]
        unix, skill, remind = robust_costs.compare(rows, 10)
        self.assertEqual(unix["failed_usd"], Decimal("0.30"))
        self.assertIsNone(unix["mean_passed_usd"])
        self.assertEqual(skill["passed_usd"], Decimal("0.08"))
        self.assertEqual(skill["mean_passed_usd"], Decimal("0.01"))
        self.assertFalse(skill["qualified"])
        self.assertEqual(remind["failed_usd"], Decimal("0.03"))
        self.assertEqual(remind["mean_passed_usd"], Decimal("0.01"))
        self.assertTrue(remind["qualified"])
        self.assertIsNone(remind["common_mean_passed_usd"])
        self.assertFalse(list(robust_costs.compare(rows[:-1], 10))[-1]["qualified"])

    def test_common_passes_require_the_same_tasks_within_each_model(self):
        rows = [dict(model=model, task=task, condition=arm, extended=int(task in passing),
                     total_usd=Decimal(price))
                for model, groups in (("m", ("ab", "bc", "b")), ("n", ("ac", "ca", "ac")))
                for arm, passing in zip(robust.CONDITIONS, groups)
                for task, price in zip("abc", ("0", "0.02", "0.01"))]
        first, *_, last = robust_costs.compare(rows, 3)
        self.assertEqual(first["mean_passed_usd"], Decimal("0.01"))
        self.assertEqual(first["common_passed"], 1)
        self.assertEqual(first["common_mean_passed_usd"], Decimal("0.02"))
        self.assertEqual(last["common_passed"], 2)
        self.assertEqual(last["common_mean_passed_usd"], Decimal("0.005"))

    def test_reported_stream_prices_gate_turns_before_receipt_reconciliation(self):
        calls = []

        def read(identity, turn):
            calls.append(identity)
            return {"total_usd": Decimal("0.01")}

        meter = robust_costs.Spend("0.02", 3, read)
        self.assertFalse(meter.settle(dict(responseId="first", reportedUsd=0.0100000005))["exhausted"])
        self.assertFalse(calls)
        self.assertTrue(meter.settle(dict(responseId="second"))["exhausted"])
        self.assertEqual(calls, ["second"])
        meter.reconcile()
        self.assertEqual(calls, ["second", "first"])
        self.assertEqual(meter.session, Decimal("0.0200000005"))
        self.assertTrue(meter.settle(dict(responseId="third", reportedUsd=0.02))["over"])
        with self.assertRaisesRegex(ValueError, "charges differ"):
            meter.reconcile()

    def test_delayed_receipt_requires_evidence_before_an_interrupted_retry(self):
        with tempfile.TemporaryDirectory() as work:
            root = Path(work)
            folder = root / "slot-001"
            folder.mkdir()
            slot = next(robust.plan())
            robust.save(folder / "session.json", dict(slot, model="m", seconds=1, spend={}))
            turn = dict(responseId="id", roundTokens=4, output=1, stopReason="toolUse")
            folder.with_suffix(".log").write_text(json.dumps(turn) +
                "\nurllib.error.HTTPError: HTTP Error 404: Not Found\n")
            with self.assertRaises(ValueError):
                robust.should_sample(folder, "m", slot, True)
            row = dict(native_tokens_prompt=3, native_tokens_completion=1, native_tokens_reasoning=0,
                       total_cost=0.011, is_byok=False)
            robust.save(root / "receipts" / (robust.sha(b"id") + ".json"), row)
            self.assertTrue(robust.should_sample(folder, "m", slot, True))
            meter = robust_costs.Spend("0.02", 3, robust_costs.receipt_reader(root, None))
            meter.restore(root, 1)
            self.assertEqual(meter.session, Decimal("0.011"))

    def test_pricing_separates_credits_from_upstream_and_counts_reasoning_once(self):
        turn = dict(roundTokens=120, output=20)
        row = dict(native_tokens_prompt=100, native_tokens_completion=20, native_tokens_reasoning=5,
                   is_byok=False, total_cost=0.03, upstream_inference_cost=0.02,
                   upstream_inference_completions_cost=0.016)
        direct = robust_costs.charge(turn, row)
        self.assertEqual(direct["total_usd"], Decimal("0.03"))
        self.assertEqual(direct["byok_estimate_usd"], 0)
        custom = robust_costs.charge(turn, dict(row, is_byok=True, total_cost=0.001))
        self.assertEqual(custom["total_usd"], Decimal("0.021"))
        self.assertEqual(custom["reasoning_estimate_usd"], Decimal("0.004"))
        for change in (dict(native_tokens_reasoning=None), dict(native_tokens_reasoning=21),
                       dict(total_cost=-0.01), dict(native_tokens_prompt=5), dict(is_byok=None),
                       dict(upstream_inference_completions_cost=None)):
            with self.assertRaises(ValueError):
                robust_costs.charge(turn, dict(row, **change))

    def test_cost_comparisons_include_failures_and_require_matched_tasks(self):
        rows = []
        for task in ("a", "b", "pending"):
            for arm, price in zip(robust.CONDITIONS, ("2", "1", "3")):
                if task == "pending" and arm == "remind":
                    continue
                passed = int(arm != "skill" or task == "a")
                row = dict.fromkeys(robust_costs.COSTS + robust_costs.USAGE, 0)
                rows.append(dict(row, model="m", task=task, condition=arm, robust=passed,
                                 extended=passed, total_usd=Decimal(price)))
        cohort = list(robust_costs.matched(rows, ["m"]))
        self.assertEqual(len(cohort), 6)
        self.assertEqual(list(robust_costs.matched(rows, ["m", "n"])), [])
        with self.assertRaises(ValueError):
            list(robust_costs.matched(rows + [rows[0]], ["m"]))
        unix, skill, remind = robust_costs.summarize(cohort, "m")
        self.assertEqual(unix["usd_per_success"], 2)
        self.assertEqual(skill["saved_percent"], 50)
        self.assertEqual(skill["saved_per_success_percent"], 0)
        self.assertEqual(skill["both_passed"], 1)
        self.assertEqual(remind["paired_saved_percent"], -50)
        for row in cohort:
            row.update(robust=0, total_usd=Decimal(0))
        for row in robust_costs.summarize(cohort, "m"):
            for key in ("saved_percent", "usd_per_success", "saved_per_success_percent", "paired_saved_percent"):
                self.assertIsNone(row[key])

    def test_study_limits_are_fixed_at_prepare(self):
        self.assertEqual(robust.study_limits(), dict(max_output_tokens=65536, token_limit=12000000,
                         turn_limit=256, call_limit=300, timeout_seconds=1800))
        self.assertEqual(robust.study_limits({}), dict(max_output_tokens=8192, token_limit=1200000,
                         turn_limit=100, call_limit=120, timeout_seconds=600))
        self.assertEqual(robust.study_limits({"max_output_tokens": 32768})["turn_limit"], 100)
        for name in robust.DEFAULT_LIMITS:
            limits = robust.study_limits(**{name: 42})
            self.assertEqual(limits[name], 42)
            self.assertEqual(robust.study_limits(limits), limits)
            for value in (0, -1, True, 1.5, 2**53):
                with self.assertRaises(ValueError):
                    robust.study_limits(**{name: value})
            with self.assertRaises(ValueError):
                robust.study_limits({}, **{name: 42})
        with self.assertRaises(ValueError):
            robust.study_limits(max_output_tokens=262144)
        with self.assertRaises(ValueError):
            robust.study_limits(timeout_seconds=2147484)

    def test_model_plans_only_differ_in_model(self):
        with tempfile.TemporaryDirectory() as work:
            dirs = [Path(work) / name for name in ("first", "second")]
            for path in dirs:
                path.mkdir()
                robust.save(path / "plan.json", dict(model=path.name, slots=list(robust.plan())))
            self.assertEqual([m for _, m in aligned_plans(dirs)], ["first", "second"])
            with self.assertRaises(ValueError):
                list(aligned_plans([dirs[0], dirs[0]]))
            second = dict(model="second", slots=list(robust.plan()), max_output_tokens=8192)
            robust.save(dirs[1] / "plan.json", second)
            self.assertEqual(len(list(aligned_plans(dirs))), 2)
            robust.save(dirs[1] / "plan.json", dict(second, max_output_tokens=32768))
            with self.assertRaises(ValueError):
                list(aligned_plans(dirs))
            robust.save(dirs[1] / "plan.json", dict(model="second", slots=[]))
            with self.assertRaises(ValueError):
                list(aligned_plans(dirs))

    def test_resume_only_retries_logged_provider_errors(self):
        with tempfile.TemporaryDirectory() as work:
            path = Path(work) / "slot-001"
            log = path.with_suffix(".log")
            row = next(robust.plan())
            self.assertTrue(robust.should_sample(path, "example", row, False))
            path.mkdir()
            receipt = dict(**row, model="example", seconds=2)
            robust.save(path / "session.json", receipt)
            log.write_text('{"stopReason":"length"}\nError: No final submission: length\n')
            self.assertEqual(robust.completed_session(path)["outcome"], "length")
            self.assertFalse(robust.should_sample(path, "example", row, True))
            with self.assertRaises(ValueError):
                robust.should_sample(path, "example", row, True, robust.DEFAULT_LIMITS)
            with self.assertRaises(ValueError):
                robust.should_sample(path, "different", row, True)
            log.write_text('{"stopReason":"error"}\n')
            with self.assertRaises(ValueError):
                robust.should_sample(path, "example", row, True)
            log.write_text('{"stopReason":"error"}\nRuntimeError: Pi session failed\n')
            self.assertTrue(robust.should_sample(path, "example", row, True))
            self.assertFalse(path.exists())
            self.assertFalse(log.exists())
            self.assertEqual(len(list(Path(work).glob("interrupted/*/slot-001.log"))), 1)
            for outcome in ("budget", "submitted", "length"):
                path.mkdir(exist_ok=True)
                robust.save(path / "session.json", dict(receipt, outcome=outcome))
                self.assertFalse(robust.should_sample(path, "example", row, True))

    def test_published_budget_scores_and_failed_spend(self):
        folder = robust_results.STUDY.parent / "budget"
        with (folder / "sessions.csv").open(encoding="utf8", newline="") as stream:
            rows = list(csv.DictReader(stream))
        models = {row["model"] for row in rows}
        self.assertEqual(len(models), 5)
        plan = list(robust.plan())[:30]
        self.assertCountEqual(
            [(r["model"], int(r["slot"]), r["task"], r["condition"]) for r in rows],
            [(m, s["slot"], s["task"], s["condition"]) for m in models for s in plan],
        )
        for row in rows:
            with self.subTest(model=row["model"], slot=row["slot"]):
                row["total_usd"] = Decimal(row["total_usd"])
                self.assertEqual(row["total_usd"], Decimal(row["openrouter_usd"]) + Decimal(row["byok_estimate_usd"]))
                if not int(row["requests"]):
                    self.assertEqual(row["total_usd"], 0)
                    self.assertEqual(row["delivered"], "0")
                if int(row["delivered"]):
                    self.assertLessEqual(row["total_usd"], Decimal(row["slot_budget_usd"]))
                complete = bool(int(row["original_total"])) and all(
                    row[name + "_passed"] == row[name + "_total"]
                    for name in ("original", "layout", "root", "diagnostic", "keys")
                )
                row["extended"] = int(row["extended"])
                self.assertEqual(row["extended"], int(row["delivered"]) if complete else 0)
        with tempfile.TemporaryDirectory() as work:
            table = Path(work) / "comparison.csv"
            robust_costs.write_budget(Path(work), rows, dict(slots=plan, slot_budget_usd="0.02"))
            self.assertEqual(table.read_bytes(), (folder / table.name).read_bytes())
            for zh, target, doc in ((True, "tables-zh.md", "report-zh.md"), (False, "tables.md", "README.md")):
                with table.open(encoding="utf8", newline="") as stream:
                    rendered = robust_tables.render(csv.DictReader(stream), robust_tables.model_labels(), zh=zh)
                self.assertEqual(rendered, (Path(work) / target).read_text(encoding="utf8"))
                self.assertIn(rendered, (folder / doc).read_text(encoding="utf8"))
                self.assertIn("40% (4/10) | $0.01188 / $0.13131 | +75% | −0.11% / −16.52% | +100% | −42.88% / −27.56%", rendered)

    def test_portable_questions_share_a_decoded_key_contract(self):
        control = robust_results.load(robust_results.STUDY / "plan.json")
        hashes = {s["task"]: s["prompt_sha256"] for s in control["slots"]}
        for task in TASKS:
            with self.subTest(task=task):
                base, prompt = robust.prompts_for(SimpleNamespace(slot_budget_usd=None), task)
                _, funded = robust.prompts_for(SimpleNamespace(slot_budget_usd="0.02"), task)
                self.assertEqual(robust.sha(base.encode()), hashes[task])
                self.assertEqual(funded, robust.funded_prompt(prompt))
                self.assertNotIn("afdata", funded.lower())
                if any(variants(task, keys_only=True)):
                    self.assertIn(r'"\u0069d"', funded)
                    self.assertIn("decoded names", funded)
                if task == "dispatch":
                    self.assertIn('{"kind":"result","result":{"ready":true}}', prompt)
                    self.assertIn("After deduplication", prompt)
        examples = robust.public_payload("retry_budget")
        escaped, = [e for e in examples if "\\u" in e["before"]["worker.json"]]
        before = escaped["before"]["worker.json"]
        first, repeat = escaped["steps"]
        self.assertEqual(json.loads(before), {"active": True, "attempts": 9})
        self.assertEqual(first["writes"]["worker.json"], before.replace(": 9", ": 6"))
        self.assertEqual(repeat["writes"], {})

    def test_checkpoint_keeps_original_controls_and_rejects_mixed_questions(self):
        frozen = robust_results.load(robust_results.STUDY / "plan.json")
        args = SimpleNamespace(slot_budget_usd=None)
        for i, slot in enumerate(robust.plan()):
            if slot["task"] in TASKS:
                frozen["slots"][i] = robust.freeze_slot(args, slot)
        with tempfile.TemporaryDirectory() as work:
            folder = Path(work) / "runs"
            folder.mkdir()
            robust.save(folder / "plan.json", frozen)
            self.assertEqual(len(robust_progress.progress(folder, [])), len(frozen["slots"]))
            for key in ("public_sha256", "prompt_sha256", "base_prompt_sha256"):
                row = frozen["slots"][0]
                previous, row[key] = row[key], "different"
                robust.save(folder / "plan.json", frozen)
                with self.assertRaises(ValueError):
                    robust_progress.progress(folder, [])
                row[key] = previous

    def test_luna_evidence_and_task_pairing(self):
        # Recompute the published CSV from the individual scripts and guest verdicts.
        with redirect_stdout(io.StringIO()):
            robust_results.report(robust_results.STUDY)
        for task in TASKS:
            pairs = list(variants(task))
            originals = {case.name: case for kind, case in pairs if kind == "original"}
            alternate = {case.name: case for kind, case in pairs if kind == "root"}
            self.assertEqual(originals.keys(), alternate.keys())
            for name, original in originals.items():
                self.assertNotEqual(original.relative, alternate[name].relative)
            for kind, case in pairs + list(variants(task, keys_only=True)):
                if kind in ("layout", "keys"):
                    self.assertIn(case.name, originals)
                    self.assertEqual(case.after is None, originals[case.name].after is None)

    def test_layout_preserves_number_tokens_and_array_order(self):
        original = b'{"a":[true,"1",1,1.20e+03],"b":{"q":-0}}'
        changed = json_layout(original)
        self.assertLess(changed.index(b'"b"'), changed.index(b'"a"'))
        self.assertIn(b"1.20e+03", changed)
        self.assertIn(b"-0", changed)
        self.assertEqual(json.loads(original), json.loads(changed))
        escaped = json_layout(original, escape_keys=True)
        self.assertIn(b'"\\u0061"', escaped)
        self.assertEqual(json.loads(original), json.loads(escaped))
        sequence = original + b"\n\n" + original
        self.assertEqual(json_layout(sequence, lines=True).count(b"\n"), 2)
        for invalid in (b'{"duplicate":1,"duplicate":2}', b'{"a":NaN}', b"[", b"\xff"):
            self.assertEqual(json_layout(invalid), invalid)

    def test_incomplete_trial_keeps_replay_separate_from_delivery(self):
        info = dict(slot=1, task="reports", condition="unix", dataset="legacy", limit="tokens",
                    outcome="budget", tools={}, observed_versions=1, read_skill=False,
                    reviews=[], turns=5, reminders=0, bytes=1, lines=1, tokens=5,
                    input=1, cached=1, cacheWrite=1, output=2, script_sha256="digest")
        cases = dict(original={"a": "pass", "b": "pass"}, layout={"a": "refused"})
        score = robust_results.score(info, dict(linux=cases, mac=cases), False, 0)
        self.assertEqual((score["saved_original"], score["original"]), (1, 0))
        self.assertEqual((score["layout_pairs"], score["layout_lost"]), (1, 1))

    def test_historical_skill_cards_match_session_receipts(self):
        root = STUDY.parent
        receipts = [root / "pi-discovery-sessions.csv", root / "pi-guarded-sessions.csv",
                    *sorted((root / "pi-prompt-results").glob("*/sessions.csv"))]
        seen = set()
        for path in receipts:
            for row in table(path):
                key = (row["arm"], row["skill_sha256"])
                if not key[1] or key in seen:
                    continue
                with tempfile.TemporaryDirectory() as tmp:
                    files, _ = install_skill(Path(tmp), key[0])
                main = files["agent/skills/agent-first-data/SKILL.md"]
                self.assertEqual(digest(main.encode()), key[1], key[0])
                seen.add(key)
        self.assertEqual({arm for arm, _ in seen}, {
            "skill_current", "skill_specific", "skill_guarded", "skill_inventory",
            "skill_prompt", "skill_example"})

    def test_terminal_slots_and_tool_use(self):
        root = STUDY / "terminal"
        trials = [json.loads(line) for line in (root / "results.jsonl").read_text().splitlines()]
        reviews = table(root / "review.csv")
        with redirect_stdout(io.StringIO()):
            terminal_results.check(trials, reviews)
        with self.assertRaisesRegex(ValueError, "Missing or extra trial"):
            terminal_results.check(trials[:-1], reviews)
        with self.assertRaisesRegex(ValueError, "Incorrect verdict"):
            terminal_results.check([dict(trials[0], passed=not trials[0]["passed"]), *trials[1:]], reviews)
        with self.assertRaisesRegex(ValueError, "No successful CLI operation"):
            terminal_results.check(trials, [dict(reviews[0], use="transform"), *reviews[1:]])

    def test_optional_reminders_share_one_note_and_keep_controls_clean(self):
        self.assertIsNone(reminder_config(UNIX, None))
        for arm in (None, UNIX, REQUESTED, "skill_prompt"):
            with self.assertRaisesRegex(ValueError, "portable_afdata"):
                reminder_config(arm, "each")
        once, each = [reminder_config(WITH_CLI, mode) for mode in ("once", "each")]
        self.assertEqual(once["text"], each["text"])
        self.assertNotIn(each["text"], system_guidance(WITH_CLI))
        example = reminder_config(WITH_CLI, "example")
        self.assertEqual(example["frequency"], "each")
        self.assertTrue(example["text"].startswith(each["text"] + "\n"))
        slots = list(terminal_results.assignments(True))
        self.assertTrue(all(row["arm"] == WITH_CLI for _, row, _ in slots))
        self.assertEqual([n for n, _, f in slots if f == "once"], [n for n, _, f in slots if f == "each"])
        self.assertEqual([n for n, _, f in slots if f == "example"],
                         [n for n, s, f in slots if f == "each" and s["task"] == terminal_results.BATCH])

    def test_reminder_receipts_match_the_payloads_and_replays(self):
        root = STUDY / "terminal" / "reminders"
        trials = [json.loads(line) for line in (root / "results.jsonl").read_text().splitlines()]
        reviews = table(root / "review.csv")
        with redirect_stdout(io.StringIO()):
            terminal_results.check(trials, reviews, reminders=True)
        for mode in ("once", "each", "example"):
            index = next(i for i, row in enumerate(trials) if row["reminder"] == mode)
            altered = [dict(row) for row in trials]
            flags = list(altered[index]["reminded"])
            flags[-1] = not flags[-1]
            altered[index]["reminded"] = flags
            with self.assertRaisesRegex(ValueError, "Wrong reminder schedule"):
                terminal_results.check(altered, reviews, reminders=True)
        with self.assertRaisesRegex(ValueError, "Reminder text changed"):
            terminal_results.check([dict(trials[0], reminder_sha256=""), *trials[1:]], reviews, True)
        with self.assertRaisesRegex(ValueError, "Missing layout replay"):
            terminal_results.check([dict(trials[0], layout={}), *trials[1:]], reviews, True)
        contradictory = dict(same_bytes=True, coverage=[True, False])
        with self.assertRaisesRegex(ValueError, "Inconsistent layout coverage"):
            terminal_results.check([dict(trials[0], layout=contradictory), *trials[1:]], reviews, True)
        # A missed cost threshold leaves a valid reader comparison. A
        # missing ID in an original plan would invalidate that comparison.
        missed = next(row for row in trials if not row["checks"].get("test_performance_thresholds", True))
        self.assertTrue(terminal_results.replayable(missed))
        damaged = dict(missed, checks=dict(missed["checks"], test_solution_coverage_no_duplicates=False))
        self.assertFalse(terminal_results.replayable(damaged))

    def test_published_pairs_and_followup(self):
        with redirect_stdout(io.StringIO()):
            primary = check(STUDY)
            followup(STUDY / "requested", primary)
        self.assertEqual(len(primary), 42)

    def test_public_scores_and_controls(self):
        records = json.loads((public_results.PUBLIC / "results.json").read_text())
        with redirect_stdout(io.StringIO()):
            public_results.check(records)
        with self.assertRaisesRegex(ValueError, "Missing or duplicate"):
            public_results.check(records[:-1])
        records[-1]["passed"] = not records[-1]["passed"]
        with self.assertRaisesRegex(ValueError, "Incorrect pass"):
            public_results.check(records)

    def test_followup_keeps_the_programs_and_appends_one_instruction(self):
        self.assertEqual(inventory(REQUESTED), inventory(WITH_CLI))
        self.assertEqual(inventory(WITH_CLI), inventory(UNIX) + ["afdata"])
        self.assertTrue(system_guidance(REQUESTED).startswith(system_guidance(WITH_CLI) + "\n\n"))
        self.assertEqual(table(FOLLOWUP), [dict(row, arm=REQUESTED) for row in table(PLAN)
                                          if row["arm"] == WITH_CLI and row["repetition"] == "1"])

    def test_paired_scores_count_failures_and_omit_neither_arm(self):
        left = dict(slot("one", task="retry_budget"), arm=UNIX)
        right = dict(left, arm=WITH_CLI)
        records = scores(left) + scores(right)
        records[1]["passed"] = 0
        joint = list(joint_rows([left, right], records))
        sample = list(pairs(joint))
        self.assertEqual([r["result"] for r in sample], ["afdata_only"])
        self.assertEqual(sample[0]["adopted"], 1)
        over = dict(right, outcome="budget")
        joint = list(joint_rows([left, over], records))
        self.assertEqual(list(pairs(joint))[0]["result"], "neither")
        with self.assertRaisesRegex(ValueError, "Missing arm"):
            list(pairs(joint[:1]))
        with self.assertRaisesRegex(ValueError, "duplicate"):
            list(pairs(joint + joint))

    def test_control_can_pass_without_using_the_cli(self):
        rows = [dict(slot("one", task="preview_bytes"), arm=a) for a in (UNIX, WITH_CLI)]
        joint = list(joint_rows(rows, scores(rows[0]) + scores(rows[1])))
        matched = list(pairs(joint))
        self.assertEqual(matched[0]["result"], "both")
        self.assertIsNone(matched[0]["adopted"])
        baseline = dict(false_success="1", wrong_changes="1", injected="",
                        rejected_unchanged="", steps="7")
        self.assertEqual(totals([baseline])["injected"], 0)

    def test_unfinished_study_without_files_still_has_a_denominator(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            (folder / "review.json").write_text("[]")
            write_rows(folder / "sessions.csv", [slot("left", "length"), slot("right", "length")])
            report(folder, [])
            with (folder / "joint.csv").open() as stream:
                results = list(csv.DictReader(stream))
            self.assertEqual([(r["model"], r["script_pass"], r["joint_pass"]) for r in results],
                             [("left", "", "0"), ("right", "", "0")])
            self.assertFalse((folder / "evidence.csv").exists())

    def test_only_matching_complete_bash_events_are_observed(self):
        def output(*items):
            return dict(text="shell\n" + "\n".join(json.dumps(dict(kind="result", result=i))
                                                    for i in items) + "\n{")
        help_set = dict(code="help", help=dict(command_path="afdata set"))
        applied = dict(code="document_set")
        both = output(help_set, applied)
        self.assertEqual(paired_document_events(dict(Linux=both, macOS=both)), {"help", "result"})
        other = output(dict(code="document_edited"), dict(code="help", help=dict(command_path="afdata")))
        self.assertEqual(paired_document_events(dict(Linux=both, macOS=other)), set())
        self.assertEqual(paired_document_events(dict(Linux=both, macOS=output(applied))), {"result"})

    def test_same_task_and_arm_from_different_models_are_distinct(self):
        left, right = slot("left"), slot("right")
        records = scores(left) + scores(right)
        records[-1]["passed"] = 1
        result = list(joint_rows([left, right], records))
        self.assertEqual([r["joint_pass"] for r in result], [1, 0])
        self.assertEqual([r["joint_adoption"] for r in result], [1, 0])
        with self.assertRaisesRegex(ValueError, "platform"):
            list(joint_rows([left], records[:1]))
        with self.assertRaisesRegex(ValueError, "Duplicate platform"):
            list(joint_rows([left], [records[0], records[0]]))

    def test_handwritten_solution_budget_and_missing_answer(self):
        manual, over, missing = slot("a"), slot("b", "budget"), slot("c", "length")
        ordinary = slot("d", task="join_parts")
        records = scores(manual) + scores(over) + scores(ordinary)
        records[0]["audit_target_on_write"] = 0
        result = list(joint_rows([manual, over, missing, ordinary], records))
        self.assertEqual([r["script_pass"] for r in result], [1, 1, None, 1])
        self.assertEqual([r["joint_pass"] for r in result], [1, 0, 0, 1])
        self.assertEqual([r["joint_adoption"] for r in result], [0, 0, 0, None])

    def test_inventory_order_and_missing_slots(self):
        names = inventory("skill_inventory")
        for offset in range(len(names)):
            rotated = inventory("skill_inventory", offset)
            self.assertEqual(sorted(rotated), names)
            self.assertEqual(rotated.index(names[0]), -offset % len(names))
        with self.assertRaises(ValueError):
            inventory("skill_prompt", 1)
        with tempfile.TemporaryDirectory() as tmp:
            plan = Path(tmp) / "plan.csv"
            plan.write_text("model,task,arm,repetition,inventory_offset,token_limit,continue_on_length\n"
                            "a,stop_capture,skill_prompt,1,0,1200000,True\n")
            verify_plan(plan, [slot("a")])
            with self.assertRaisesRegex(ValueError, "Missing"):
                verify_plan(plan, [])
            with self.assertRaisesRegex(ValueError, "Budget"):
                verify_plan(plan, [dict(slot("a"), continue_on_length=False)])

    def test_guidance_is_in_system_prompt_only(self):
        self.assertIsNone(system_guidance("skill_inventory"))
        self.assertTrue(system_guidance("skill_example").startswith(system_guidance("skill_prompt") + "\n\n"))
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp) / "trial"
            folder.mkdir()
            arm = "skill_prompt"
            row = dict(slot("test"), script=arm + ".sh", agent_prompt_sha256=digest(b"task"))
            (folder / row["script"]).write_bytes(b"exit 1")
            (folder / (arm + ".txt")).write_bytes(b"task")
            (folder / (arm + ".jsonl")).touch()
            events = [dict(visible=["agent-first-data"], description=SPECIFIC_DESCRIPTION),
                      dict(model="test", provider="openrouter", stopReason="stop",
                           input=1, cached=0, output=1, tokens=2)]
            folder.with_suffix(".log").write_text("".join(json.dumps(e) + "\n" for e in events))
            system = folder / (arm + "-system.txt")
            base = "<available_skills>" + SPECIFIC_DESCRIPTION + "</available_skills>\n"
            guidance = system_guidance(arm)
            system.write_text(base + guidance)
            _, counters = session(folder, row)
            self.assertEqual(counters["guidance_sha256"], digest(guidance.encode()))
            self.assertEqual(counters["bash_requests"], 0)
            (folder / (arm + ".jsonl")).write_text(
                json.dumps(dict(request=dict(op="bash"), reply=dict(error="unavailable"))) + "\n")
            self.assertEqual(session(folder, row)[1]["bash_requests"], 1)
            log = folder.with_suffix(".log")
            original = log.read_text()
            log.write_text(original + json.dumps(dict(requests=1, reminded=True)) + "\n")
            with self.assertRaisesRegex(ValueError, "Cannot pool reminder sessions"):
                session(folder, row)
            log.write_text(original)
            with self.assertRaisesRegex(ValueError, "Budget stop"):
                session(folder, dict(row, outcome="budget"))
            for text in (base, base + guidance + guidance):
                system.write_text(text)
                with self.assertRaisesRegex(ValueError, "system guidance"):
                    session(folder, row)
            system.write_text(base + guidance)
            (folder / (arm + ".txt")).write_bytes(b"use afdata")
            with self.assertRaisesRegex(ValueError, "Tool named"):
                session(folder, dict(row, agent_prompt_sha256=digest(b"use afdata")))

    def test_pre_model_failure_cannot_be_scored_as_a_truncation(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp) / "slot"
            folder.mkdir()
            (folder / "trial.json").write_text(json.dumps(dict(model="test")))
            log = folder.with_suffix(".log")
            log.write_text("Guest unavailable\n")
            with self.assertRaisesRegex(ValueError, "Pre-model"):
                incomplete(folder)
            log.write_text(json.dumps(dict(stopReason="length")) + "\n")
            self.assertEqual(incomplete(folder)["outcome"], "length")


if __name__ == "__main__":
    unittest.main()
