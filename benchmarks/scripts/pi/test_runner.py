"""Offline runner regressions. No provider, runtime, executable submissions or key required."""

from codecs import BOM_UTF8
from concurrent.futures import ThreadPoolExecutor
from decimal import Decimal
from io import BytesIO
import json
import os
from pathlib import Path
import sys
import tempfile
import threading
from types import SimpleNamespace
import unittest
from unittest.mock import patch
from urllib.error import HTTPError

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE.parent)]
import desktop
import desktop_vm
import native_controls
import native_pi
import operation_audit
import robust
import robust_costs
import robust_results
import run
import runner
import runner_billing as billing
import runner_report
import runner_smoke
import supplement
import utm_guest
import windows_bench


class ControllerTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.dest = Path(temp.name)
        self.study = robust_results.load(runner.STUDY)
        self.slots = list(robust.plan(self.study["tasks"], ["unix", "required"]))
        self.args = SimpleNamespace(model="sample", slots=self.slots, runs=self.dest,
                                    slot_budget_usd="0.20", limits=robust.DEFAULT_LIMITS, upstream="fixed")
        self.payload = dict(model="sample", stream=True, messages=[dict(content=native_pi.AVAILABILITY)],
                            tools=[dict(function=dict(name=t)) for t in ("read", "edit", "write", "bash")])

    def test_exclusive_lock(self):
        with runner.exclusive(self.dest):
            with self.assertRaisesRegex(ValueError, "Another controller"), runner.exclusive(self.dest):
                self.fail()
        with runner.exclusive(self.dest):
            pass

    def test_resume_cannot_expand_pilot_by_default(self):
        cmd = SimpleNamespace(action="start", pilot=True, full=False)
        self.assertEqual(runner.scope(self.dest, cmd), (3,))
        cmd.action, cmd.pilot = "resume", False
        self.assertEqual(runner.scope(self.dest, cmd), (3,))
        cmd.full = True
        self.assertEqual(runner.scope(self.dest, cmd), (3, 11, 41))

    def test_parallel_pairs_one_model_and_across_models(self):
        order = {}
        barrier = threading.Barrier(6, timeout=5)

        def sample(args, row):
            pair = order.setdefault((args.model, row["task"]), [])
            pair.append(row["condition"])
            if len(pair) == 1:
                barrier.wait()

        models = [self.args, SimpleNamespace(model="second", slots=self.slots)]
        with patch.object(runner, "sample", sample):
            runner.schedule(models, 0, 3, 8, lambda: False)
        self.assertEqual(len(order), 6)
        for model in models:
            for index, task in enumerate(self.study["tasks"][:3]):
                expected = ["unix", "required"] if index % 2 == 0 else ["required", "unix"]
                self.assertEqual(order[model.model, task], expected)

    def test_pause_drains_started_session(self):
        stop = threading.Event()
        with patch.object(runner, "sample", side_effect=lambda *_: stop.set()) as sample:
            runner.schedule([self.args], 0, 3, 1, stop.is_set)
        self.assertEqual(sample.call_count, 1)

    def test_failed_session_signals_other_platforms_before_draining(self):
        stop = threading.Event()
        with patch.object(runner, "sample", side_effect=ValueError("guest failed")) as sample:
            with self.assertRaisesRegex(ValueError, "guest failed"):
                runner.schedule([self.args], 0, 3, 1, stop.is_set, on_failure=stop.set)
        self.assertTrue(stop.is_set())
        sample.assert_called_once()

    def test_skip_graded_and_ungraded_submissions(self):
        folder = runner.slot_folder(self.args, self.slots[0])
        folder.mkdir()
        for outcome in ("submitted", "budget", "length"):
            robust.save(folder / "session.json", dict(outcome=outcome))
            runner.sample(self.args, self.slots[0])
            self.assertEqual(robust.completed_session(folder)["outcome"], outcome)

    def test_gate_does_not_reward_help_or_drafts(self):
        batch = [dict(r, delivered="1", outcome="submitted", read_skill="1", json_help_events="2", used="0")
                 for r in self.slots[:6]]
        self.assertIn("暂停", runner_report.gate(batch))
        batch[1]["used"] = "1"
        self.assertIsNone(runner_report.gate(batch))
        batch[1].update(delivered="0", outcome="budget")
        self.assertIn("暂停", runner_report.gate(batch))
        batch[2]["used"] = "1"
        self.assertIn("未交付", runner_report.gate(batch))

    def test_credible_use_needs_successful_data_call(self):
        calls = [dict(operation=op, status=code) for op, code in [
            ("discovery", 0), ("shell", 0), ("other", 0), ("read", 1), ("values", 0)]]
        self.assertEqual(operation_audit.successful(calls), ["values"])
        for answer in ("OK", "{}", '["a"]', '{"afdata_unavailable":" "}'):
            self.assertIsNone(native_pi.exception_reason(answer))
        self.assertEqual(native_pi.exception_reason('{"afdata_unavailable":"binary concatenation"}'),
                         "binary concatenation")

    def test_linux_plan_does_not_change_historical_prompts(self):
        _, before = robust.prompts_for(self.args, "reports")
        self.args.platforms = ("linux",)
        _, after = robust.prompts_for(self.args, "reports")
        self.assertIn("macOS Bash 3.2", before)
        self.assertNotIn("macOS", after)
        self.assertNotIn("afdata", after)
        self.assertEqual(set(robust_results.platforms({})), {"linux", "darwin"})
        with self.assertRaises(ValueError):
            robust_results.platforms(dict(native_pi=dict(platforms=[])))

    def test_plain_help_count_is_per_session(self):
        folder = self.dest / "slot-002"
        folder.mkdir()
        for _ in range(2):
            native_pi.append(folder / "portable_afdata.jsonl", dict(request=dict(
                op="bash", command="afdata query --help --output plain")))
        message = runner_report.help_requests(self.dest, [self.slots[1], self.slots[2]])
        self.assertIn("1/2", message)
        self.assertIn("其中 1 个", message)

    def test_routing_is_chosen_on_host(self):
        body = billing.request_body(dict(self.payload, provider=dict(order=["unknown"]), plugins=[{}],
                                         models=["other"], max_tokens=999999), self.args)
        self.assertEqual(body["provider"], dict(order=["fixed"], only=["fixed"], allow_fallbacks=False))
        self.assertEqual(body["max_tokens"], 65536)
        self.assertTrue({"plugins", "models"}.isdisjoint(body))
        with self.assertRaises(ValueError):
            billing.request_body(dict(self.payload, model="other"), self.args)
        with self.assertRaises(ValueError):
            billing.request_body(dict(self.payload, tools=[]), self.args)

    def test_accounting_counts_byok_without_double_counting_cache(self):
        usage = dict(cost=0.002, is_byok=True, cost_details=dict(upstream_inference_cost=0.01),
                     prompt_tokens=80, completion_tokens=12, prompt_tokens_details=dict(cached_tokens=60))
        chunk = dict(id="id", choices=[dict(finish_reason="stop")], usage=usage)
        turn = billing.parse_reply("data: " + json.dumps(chunk), "sample")
        self.assertEqual((turn["reportedUsd"], turn["roundTokens"], turn["cached"], turn["input"]),
                         (0.012, 92, 60, 20))
        with self.assertRaises(ValueError):
            billing.parse_reply("data: [DONE]", "sample")

    def test_concurrent_ledger_and_duplicates(self):
        ledger = billing.Ledger(self.args, None, "offline")
        with ThreadPoolExecutor(max_workers=8) as pool:
            list(pool.map(lambda n: ledger.record(str(n % 8), dict(responseId=str(n)), Decimal("0.01")),
                          range(160)))
        self.assertEqual(ledger.status("0")["model_usd"], "1.60")
        self.assertTrue(ledger.status("0")["exhausted"])
        self.assertFalse(ledger.status("0")["over"])
        with self.assertRaises(ValueError):
            ledger.record("0", dict(responseId="0"), Decimal("0.01"))

    def test_unresolved_post_is_not_retried(self):
        ledger = billing.Ledger(self.args, None, "offline")
        folder = self.dest / "slot-001"
        folder.mkdir()

        def lost(_):
            raise TimeoutError()

        gw = billing.Gateway(ledger, folder, self.slots[0], lost)
        with self.assertRaises(TimeoutError):
            gw.respond(self.payload)
        with self.assertRaisesRegex(ValueError, "Unresolved"):
            billing.Ledger(self.args, None, "offline")

    def test_late_receipt_retries_get_only_then_uses_cache(self):
        receipt = dict(id="late", provider_name="offline", native_tokens_prompt=80,
                       native_tokens_completion=12, native_tokens_reasoning=0,
                       total_cost=.001, is_byok=False)
        turn = dict(output=12, roundTokens=92)
        with patch.object(robust_costs, "metadata_request") as request, \
             patch.object(robust_costs.urllib.request, "build_opener") as client, \
             patch.object(robust_costs.time, "sleep") as sleep:
            read = robust_costs.receipt_reader(self.dest, None)
            opened = client.return_value.open
            opened.side_effect = [HTTPError("", 404, "late", {}, BytesIO()) for _ in range(7)] + [
                BytesIO(json.dumps(dict(data=receipt)).encode())]
            result = read("late", turn)
            self.assertEqual(result["total_usd"], Decimal("0.001"))
            self.assertGreater(sum(c.args[0] for c in sleep.call_args_list), 61)
            self.assertEqual(read("late", turn), result)
            request.assert_called_once_with("generation?id=late", None)
            self.assertEqual(opened.call_count, 8)
            for code, attempts in [(401, 1), (404, 15)]:
                opened.reset_mock()
                opened.side_effect = HTTPError("", code, "unavailable", {}, BytesIO())
                with self.assertRaises(HTTPError) as raised:
                    read("unavailable", turn)
                raised.exception.close()
                self.assertEqual(opened.call_count, attempts)

    def test_recover_known_receipt_once_and_validate_route(self):
        folder = self.dest / "slot-001"
        folder.mkdir()
        ledger = billing.Ledger(self.args, None, "offline")
        provider = runner_smoke.provider(self.args, self.slots[0])
        turn = billing.parse_reply(provider(self.payload), "sample")
        robust.save(folder / "pending.json", dict(turn=turn))
        for _ in range(2):
            ledger = billing.Ledger(self.args, None, "offline")
            self.assertEqual(ledger.status(folder.name)["session_usd"], "0.001")
        self.assertFalse((folder / "pending.json").exists())
        with self.assertRaisesRegex(ValueError, "provider"):
            billing.Ledger(self.args, None, "other")


class NativeTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.cfg = SimpleNamespace(root=self.root, study=robust_results.load(runner.STUDY),
                                   windows=self.root, mac=self.root / "afdata-mac", skill=self.root / "skill")

    def test_output_preview_drops_only_split_characters(self):
        text = "中文".encode()
        self.assertEqual(run.output_preview(BytesIO(text), 5), "中")
        self.assertEqual(run.output_preview(BytesIO(text), 6), "中文")
        self.assertEqual(run.output_preview(BytesIO(text[:5]), 5), "中\ufffd")
        self.assertEqual(run.output_preview(BytesIO(b"\xff" + text), 5), "\ufffd中")

    def test_windows_smoke_checks_the_tool_reply_before_advancing(self):
        args = next(desktop.arguments(self.cfg, "windows", smoke=True))
        (args.runs / "receipts").mkdir()
        row = args.slots[1]
        diagnostic = "At line:2 char:21\n中文标记\nParserError\nCommand exited with code 1"
        incomplete = [diagnostic.replace(lost, "") for lost in ("中文标记", "ParserError", ":2 ", "21", "code 1")]
        for output in [*incomplete, diagnostic + "\ufffd"]:
            respond = desktop.smoke_provider(args, row)
            payload = dict(model=args.model, messages=[dict(role="user", content=diagnostic)])
            respond(payload)
            payload["messages"].append(dict(role="tool", content=output))
            with self.assertRaisesRegex(ValueError, "Native Pi"):
                respond(payload)

    def test_native_prompts_match_the_real_interpreter(self):
        for name, shell, tool, script in (("windows", "PowerShell 5.1", "powershell", "solution.ps1"),
                                           ("mac", "Zsh", "bash", "solution.zsh")):
            args = next(desktop.arguments(self.cfg, name))
            self.assertEqual([r["condition"] for r in args.slots],
                             ["plain", "required", "required", "plain", "plain", "required"])
            for row in args.slots:
                target = args.target
                prompt = target.prompt(row["task"])
                self.assertIn(shell, prompt)
                self.assertIn(script, prompt)
                self.assertNotIn("afdata", prompt.lower())
                self.assertNotIn("/bin/bash", prompt)
                flags = target.config(args, row)["args"]
                self.assertIn("read," + tool + ",edit,write", flags)
                self.assertEqual("afdata" in flags[-1], row["condition"] == "required")
                self.assertNotIn("solution.sh", flags[-1])
                self.assertNotIn("Linux", flags[-1])
                if name == "mac":
                    self.assertIn("/bin/zsh -f", prompt)
                    self.assertEqual(target.config(args, row)["lang"], "en_US.UTF-8")
                else:
                    self.assertIn("$args", prompt)

    def test_zsh_grader_matches_agent_locale_even_under_c_locale(self):
        script = self.root / "solution.zsh"
        script.write_text("exit 0\n")
        case = next(iter(run.TASKS["reports"]()))
        with patch.dict(os.environ, LANG="C", LC_ALL="C"), patch.object(sys, "platform", "darwin"), \
             patch.object(run, "invoke", return_value=dict(verdict="pass")) as invoke, \
             patch.object(run.tool_policy, "install"):
            run.grade("reports", script, "plain", "sample", 0, case_list=[case])
        env = invoke.call_args.args[2]
        self.assertNotIn("LC_ALL", env)
        self.assertEqual(env["LANG"], "en_US.UTF-8")

    @unittest.skipUnless(sys.platform == "darwin", "requires macOS Zsh")
    def test_zsh_unicode_escape_in_public_and_hidden_checks(self):
        import visible
        script = self.root / "solution.zsh"
        script.write_text("printf '%b\\n' '\\u4e2d' > \"$1/message\"\n")
        example = dict(directories=[], before={}, relative=False, args=[], json_output=None,
                       steps=[dict(name="write", writes={"message": "中\n"})])
        work = self.root / "public"
        work.mkdir()
        with patch.object(Path, "cwd", return_value=self.root), patch.dict(os.environ, LANG=desktop.profiles.NATIVE_LANG):
            self.assertIsNone(visible.check(example, work, zsh=True))
        case = run.Case("write", {}, {"message": "中\n".encode()})
        with patch.dict(os.environ, LANG="C", LC_ALL="C"):
            trial = run.grade("reports", script, "plain", "sample", 0, case_list=[case])
        self.assertEqual(trial["cases"][0]["verdict"], "pass")

    def range_config(self):
        self.cfg.selection = desktop.selection(self.cfg.study, (4, 13))
        self.cfg.platforms = desktop.SYSTEMS
        self.cfg.runtime = "container"
        self.cfg.linux = self.root / "afdata-linux"
        self.cfg.archive = self.root / "pi.tar"
        self.cfg.version = "sample"
        self.cfg.key = self.root / "unused"
        return self.cfg

    def test_range_fixes_the_original_pair_order_limits_and_identity(self):
        cfg = self.range_config()
        planned = list(robust.plan(cfg.study["tasks"], ["plain", "required"]))[6:26]
        total = Decimal(0)
        seen = set()
        for platform in cfg.platforms:
            for args in desktop.arguments(cfg, platform):
                self.assertEqual(args.target.platform, platform)
                self.assertEqual(len(args.slots), 20)
                self.assertEqual(args.slots[0]["condition"], "required")
                self.assertTrue(set(cfg.selection["tasks"]) <= native_controls.sources(platform).keys())
                total += billing.Ledger(args, None, "offline").total_limit
                for item, row in zip(planned, args.slots):
                    prompt = args.target.prompt(row["task"])
                    self.assertNotIn("afdata", prompt.lower())
                    self.assertIn(args.target.filename, prompt)
                    self.assertEqual(row, dict(item, prompt_sha256=robust.sha(prompt.encode())))
                    seen.add((platform, args.model, row["task"], row["condition"]))
        self.assertEqual(len(seen), 120)
        self.assertEqual(total, Decimal("24.00"))

    def test_registered_models_keep_pilot_routes(self):
        study = self.cfg.study
        extra = "anthropic/claude-haiku-5.5"
        models = [*study["cohorts"]["fixed"]["models"], extra]
        updated = desktop.model_study(study, models)
        self.assertEqual(updated["providers"], {**study["providers"], extra: "anthropic"})
        self.assertEqual(updated["tasks"], study["tasks"])
        self.assertNotIn(extra, study["providers"])
        self.assertEqual(list(desktop.model_study(study, [extra])["providers"]), [extra])
        for invalid in ([], [extra, extra], ["unknown"]):
            with self.assertRaises(ValueError):
                desktop.model_study(study, invalid)

    def test_portable_reference_coverage(self):
        for name in desktop.SYSTEMS:
            self.assertEqual(set(native_controls.sources(name)), set(robust.TASKS))

    def test_range_rejects_invalid_or_unavailable_inputs(self):
        for bounds in ((0, 10), (3, 2), (1, 42), (15, 17)):
            with self.assertRaises(ValueError):
                desktop.selection(self.cfg.study, bounds)
        for n in (1, 2, 3, 5, 8, 11):
            allocation = desktop.allocation(desktop.SYSTEMS, n)
            self.assertTrue(all(j > 0 for j in allocation))
            self.assertEqual(sum(allocation), max(3, n))

    def test_registered_range_report_accounts_for_every_pair_and_missing_delivery(self):
        """Replay local synthetic evidence through the real report and receipt checks."""
        cfg = self.range_config()
        for name, platform, shell, interpreter in (
            ("linux", "linux", "bash", "/bin/bash"), ("mac", "darwin", "zsh", "/bin/zsh"),
            ("windows", "win32", "powershell", utm_guest.POWERSHELL),
        ):
            work = cfg.root / name
            target = desktop.target_for(cfg, name)
            target.binary.write_bytes(b"test")
            digest = robust.sha(b"test")
            trials = []
            for args in desktop.arguments(cfg, name):
                runs = args.runs
                robust.save(runs / "plan.json", dict(model=args.model, slots=args.slots, provider=args.upstream,
                            shell=target.shell, required=target.required, selection=cfg.selection, pi=cfg.version,
                            availability=target.availability, binaries={target.binary.name: digest}))
                robust.save(runs / "endpoint.json", dict(tag=args.upstream, provider_name="offline"))
                (runs / "receipts").mkdir()
                for row in args.slots:
                    folder = runner.slot_folder(args, row)
                    folder.mkdir()
                    required = row["condition"] == "required"
                    script = b"exit 0"
                    (folder / target.filename).write_bytes(script)
                    (folder / "system.txt").write_text(target.availability + (target.required if required else ""))
                    (folder / "prompt.txt").write_text(target.prompt(row["task"]))
                    trace = folder / ("portable_afdata.jsonl" if required else "portable_unix.jsonl")
                    native_pi.append(trace, dict(request=dict(op=target.tool if name != "linux" else "bash",
                                                              command="afdata --help" if required else "echo")))
                    log = folder.with_suffix(".log")
                    identity = name + args.model + folder.name
                    reply = runner_smoke.reply(dict(model=args.model), 1, None, {}, identity)
                    turn = billing.parse_reply(reply, args.model)
                    native_pi.append(log, turn)
                    native_pi.append(log, dict(calls=True, tool="write"))
                    robust.save(runs / "receipts" / (robust.sha(identity.encode()) + ".json"),
                                dict(total_cost=.001, provider_name="offline", is_byok=False, native_tokens_prompt=1000,
                                     native_tokens_completion=100, native_tokens_reasoning=0))
                    outcome = "budget" if row == args.slots[0] else "submitted"
                    robust.save(folder / "session.json", dict(row, outcome=outcome, model=args.model, seconds=1,
                                script_sha256=robust.sha(script), script_bytes=len(script), lines=1, upstream=args.upstream,
                                runtime=dict(os=platform, node="v26", arch="arm64", version="5.1.0", shell=interpreter),
                                reviews=[dict(sha256=robust.sha(script), passed=True)]))
                    for mode in ([None, "audit_cli"] if required else [None]):
                        cases = [dict(suite=suite, name=case.name, verdict="pass",
                                      requires_change=case.after is not None and case.after != case.before,
                                      changed=case.after is not None and case.after != case.before,
                                      calls=[dict(operation="read", status=0)])
                                 for keys in (False, True) for suite, case in
                                 desktop.robust_cases.variants(row["task"], keys_only=keys, windows=name == "windows")]
                        trials.append(dict(model=args.model, slot=row["slot"], task=row["task"], arm=row["condition"],
                                           script_sha256=robust.sha(script), binary_sha256=digest if required else None,
                                           platform=platform, shell=shell, execution_mode=mode, guest_os="test", cases=cases))
            robust.save(work / "trials.json", trials)
            robust.save(work / "controls.json", dict(platform={"OS": "test"} if name == "windows" else "test", trials=[]))
        with patch.object(native_controls, "verify"):
            desktop.report(cfg)
        report = (cfg.root / "report-zh.md").read_text()
        self.assertIn("共 120 个会话，正式交付 114 份", report)
        self.assertIn("核对 120 张回执", report)
        self.assertEqual(report.count("共同通过 9 题"), 6)
        self.assertEqual(report.count("10/10 份脚本有独立审计"), 6)
        self.assertEqual(report.count("有目标操作定义且观察到需改动步骤的脚本共 9 份"), 6)
        self.assertEqual(report.count("0/9 份脚本的全部已观察需改动步骤"), 6)
        self.assertEqual(report.count("| required | 10/10 | 0.0 | 0 |"), 6)
        for name in cfg.platforms:
            self.assertEqual(len((cfg.root / (name + ".csv")).read_text().splitlines()), 41)
        # A new plan freezes the available operations. Historical reports above
        # still omit jobs that had no supported operation at the time.
        from paired_evidence import native_write_targets
        for path in cfg.root.glob("*/model-*/runs/plan.json"):
            plan = json.loads(path.read_bytes())
            plan["write_targets"] = native_write_targets(plan["selection"]["tasks"])
            robust.save(path, plan)
        with patch.object(native_controls, "verify"):
            desktop.report(cfg)
        current = (cfg.root / "report-zh.md").read_text()
        self.assertEqual(current.count("有目标操作定义且观察到需改动步骤的脚本共 9 份"), 6)
        self.assertEqual(current.count("0/9 份脚本的全部已观察需改动步骤"), 6)

    def test_first_write_excludes_the_reply_requesting_it_and_ignores_shell_writes(self):
        events = [dict(roundTokens=120), dict(calls=True, tool="bash"), dict(roundTokens=270)]
        self.assertEqual(windows_bench.before_first_write(events), (None, None))
        events.extend([dict(calls=True, tool="read"), dict(roundTokens=350), dict(calls=True, tool="write"),
                       dict(roundTokens=420), dict(calls=True, tool="write")])
        self.assertEqual(windows_bench.before_first_write(events), (2, 390))

    def test_target_operation_requires_a_successful_change_in_the_same_step(self):
        from paired_evidence import audit_counts, NATIVE_WRITE_TARGETS

        def step(op, status=0, changed=True, verdict="pass", required=True):
            return dict(calls=[dict(operation=op, status=status)], changed=changed,
                        verdict=verdict, requires_change=required)
        trial = dict(task="tsv_edit", cases=[dict(runs=[
            step("read"), step("set", status=1), step("set", changed=False), step("set", verdict="damage"),
            step("set", required=False), step("edit")])])
        counts = audit_counts(trial, NATIVE_WRITE_TARGETS)
        self.assertEqual((counts["audit_write_steps"], counts["audit_target_on_write"]), (5, 1))
        for task, op in (("join_parts", "join"), ("preview_bytes", "slice")):
            trial["task"] = task
            self.assertIsNone(audit_counts(trial)["audit_target_on_write"])
            self.assertIsNone(audit_counts(trial, NATIVE_WRITE_TARGETS)["audit_target_on_write"])
            trial["cases"] = [dict(runs=[step(op, status=1), step(op)])]
            self.assertIsNone(audit_counts(trial, NATIVE_WRITE_TARGETS)["audit_target_on_write"])

    def test_windows_uses_valid_literal_names_without_losing_cases(self):
        from robust_cases import variants
        task = "list_notes"
        original = list(variants(task))
        windows = list(variants(task, windows=True))
        self.assertEqual([(s, c.name) for s, c in original], [(s, c.name) for s, c in windows])
        for (_, old), (_, new) in zip(original, windows):
            if old.name != "escape":
                self.assertEqual(new, old)
                continue
            self.assertNotEqual(new.before, old.before)
            for name in new.before:
                self.assertFalse(any(ord(c) < 32 or c in '\\"<>:|?*' for c in name))
            names = [k.split("/")[1] for k in new.before if k.startswith("notes/") and k.count("/") == 1]
            self.assertEqual(json.loads(new.after["index.json"]), sorted(names))
        windows_prompt = desktop.NativeTarget(self.cfg, "windows").prompt(task)
        self.assertNotIn("backslashes", windows_prompt)
        self.assertIn("backslashes", desktop.NativeTarget(self.cfg, "mac").prompt(task))

    def test_range_smoke_and_failed_checks_never_start_sampling(self):
        cfg = self.range_config()
        cmd = SimpleNamespace(report=False, jobs=8, smoke=True)
        for name in cfg.platforms:
            (cfg.root / name).mkdir()
        with patch("signal.signal"), patch.object(desktop, "prepare_windows"), \
             patch.object(desktop, "smoke") as check, patch.object(desktop, "authorize") as auth, \
             patch.object(desktop, "platform_run") as launch:
            desktop.run(cfg, cmd)
            self.assertEqual(check.call_count, 3)
            auth.assert_not_called()
            launch.assert_not_called()
            cmd.smoke = False
            check.side_effect = ValueError("guest failed")
            with self.assertRaisesRegex(ValueError, "guest failed"):
                desktop.run(cfg, cmd)
            auth.assert_not_called()
            for name in cfg.platforms:
                (cfg.root / name / "pause").unlink()
            check.side_effect = None
            auth.side_effect = [None] * 5 + [ValueError("route changed")]
            with self.assertRaisesRegex(ValueError, "route changed"):
                desktop.run(cfg, cmd)
            launch.assert_not_called()

    def test_pause_while_preparing_prevents_first_charge(self):
        cfg = self.range_config()
        cfg.journal = self.root / "clones"
        cmd = SimpleNamespace(report=False, jobs=8, smoke=False, prepare=False, cleanup=False)
        for name in cfg.platforms:
            (cfg.root / name).mkdir()
        def pause(*_):
            runner.execute(SimpleNamespace(directory=cfg.root, action="pause"))
        robust.save(cfg.root / "native.json", {"selection": cfg.selection})
        with patch("signal.signal"), patch.object(desktop, "prepare_selection", side_effect=pause), \
             patch.object(desktop, "smoke") as check, patch.object(desktop, "authorize") as auth, \
             patch.object(desktop, "platform_run") as launch:
            desktop.operate(cfg, cmd)
            check.assert_not_called()
            auth.assert_not_called()
            launch.assert_not_called()

    def test_native_start_and_resume_keep_the_prepared_scope(self):
        cfg = self.range_config()
        robust.save(cfg.root / "native.json", {"selection": cfg.selection})
        for name in cfg.platforms:
            for args in desktop.arguments(cfg, name):
                robust.save(args.runs / "plan.json", {"slots": args.slots})
        cmd = SimpleNamespace(action="start", directory=cfg.root, jobs=6, full=False, pilot=False, config=None)
        with patch.object(desktop, "execute") as launch:
            runner.execute(cmd)
            self.assertEqual(launch.call_args.args[0].jobs, 6)
            runner.slot_folder(args, args.slots[0]).mkdir()
            with self.assertRaisesRegex(ValueError, "Use resume"):
                runner.execute(cmd)
            cmd.action = "resume"
            runner.execute(cmd)
            cmd.full = True
            with self.assertRaisesRegex(ValueError, "registered"):
                runner.execute(cmd)
            self.assertEqual(launch.call_count, 2)

    def test_windows_replay_resumes_verified_slots_only(self):
        items = native_controls.items(self.cfg.study["tasks"][3:6], "windows")
        guest = unittest.mock.Mock()

        def grade(batch, jobs):
            return [dict(task=r["task"], model=r["model"], slot=r["slot"], arm=r["arm"],
                         script_sha256=robust.sha(r["script"].encode("utf-8-sig")), platform="win32",
                         shell="powershell", execution_mode="audit_cli" if r["audit"] else None) for r in batch]

        guest.batch.side_effect = grade
        stop = self.root / "pause"
        stop.touch()
        self.assertIsNone(desktop.windows_batches(guest, items, self.root, 1))
        stop.unlink()
        with self.assertRaisesRegex(ValueError, "Incorrect Windows trial"):
            desktop.windows_batches(guest, [dict(items[0], script="changed"), *items[1:]], self.root, 2)
        self.assertEqual(desktop.windows_batches(guest, items, self.root, 2), grade(items, 1))
        self.assertEqual([c.args[0] for c in guest.batch.call_args_list], [items[:2], items[2:]])

    def test_windows_late_directory_release_retries_cleanup_only(self):
        remove = run.shutil.rmtree
        attempted = []

        def busy_once(path):
            attempted.append(path)
            if len(attempted) == 1:
                raise PermissionError("directory still in use")
            remove(path)

        with patch.object(run, "os", SimpleNamespace(name="nt")), patch.object(run.time, "sleep"), \
             patch.object(run.shutil, "rmtree", side_effect=busy_once):
            with run.trial_directory(self.root) as case:
                (case / "result").write_bytes(b"done")
        self.assertEqual(attempted, [case, case])
        self.assertEqual(list(self.root.iterdir()), [])

    def test_windows_control_recovery_rechecks_changed_sources_and_failed_runs(self):
        refs = native_controls.items(self.cfg.study["tasks"][3:5], "windows")
        guest = unittest.mock.Mock()
        failed = True

        def grade(batch, jobs):
            return [dict(slot=r["slot"], execution_mode="audit_cli" if r["audit"] else None,
                         ok=not (failed and r["slot"] == 1 and r["audit"]), script=r["script"]) for r in batch]

        def verify(reference, trial, binary, platform):
            if not trial["ok"] or trial["script"] != reference["script"]:
                raise ValueError("bad example")

        guest.batch.side_effect = grade
        with patch.object(native_controls, "verify_trial", side_effect=verify):
            with self.assertRaisesRegex(ValueError, "bad example"):
                native_controls.windows_replay(guest, self.root, refs, "digest", 2)
            self.assertEqual(guest.batch.call_count, 2)
            failed = False
            guest.batch.reset_mock()
            recovered = native_controls.windows_replay(guest, self.root, refs, "digest", 4)
            guest.batch.assert_called_once_with([refs[1]], 4)
            self.assertEqual(recovered, grade(refs, 4))
            guest.batch.reset_mock()
            changed = [dict(r, script="new") if r["slot"] == 2 else r for r in refs]
            native_controls.windows_replay(guest, self.root, changed, "digest", 3)
            guest.batch.assert_called_once_with(changed[2:], 3)

    def test_required_guidance_covers_supported_work_without_naming_a_solution(self):
        for target in (native_pi.Bash, windows_bench.PowerShell, desktop.NativeTarget(self.cfg, "windows"),
                       desktop.NativeTarget(self.cfg, "mac")):
            text = " ".join(target.required.split())
            self.assertIn("MUST use afdata in " + target.filename + " for every supported data operation", text)
            self.assertIn("afdata_unavailable", text)
            for answer in ("query", "--directory", "reports", "csv_report"):
                self.assertNotIn(answer, text)
        card = (HERE.parents[2] / "skills/agent-first-data/SKILL.md").read_text(encoding="utf8")
        for hint in ("query --directory", "file list", "$LASTEXITCODE", "--new=", "ConvertFrom-Json"):
            self.assertIn(hint, card)
        self.assertNotIn("--max-input-bytes", card)

    def pilot_source(self):
        source = self.root / "source"
        source.mkdir()
        pkg = source / "node_modules/@earendil-works/pi-coding-agent"
        pkg.mkdir(parents=True)
        robust.save(pkg / "package.json", dict(version="sample"))
        robust.save(source / "scope.json", dict(tasks=3))
        (source / "pi.tar").write_bytes(b"agent")
        robust.save(source / "run.json", dict(smoke=False, study=self.cfg.study, runtime="container",
                                              archive_sha256=robust.sha(b"agent")))
        robust.save(source / "config.json", dict(controls=str(source), sdk=str(source), key_file="unused"))
        return source

    def test_range_resume_checks_snapshot_assets_and_task_bounds(self):
        source = self.pilot_source()
        builds = self.root / "builds"
        builds.mkdir()
        for name in desktop.BUILDS:
            (builds / name).write_bytes(name.encode())
        cmd = SimpleNamespace(directory=self.root / "selected", source=source, mac_base=None, windows_base="base",
                              platform="both", tasks=(4, 13), builds=builds, cleanup=False, report=False)
        with runner.exclusive(cmd.directory), patch.dict(runner.os.environ, CONTAINER_BIN="container"):
            cfg = desktop.configure(cmd)
            self.assertEqual(cfg.platforms, desktop.SYSTEMS)
            self.assertEqual(cfg.linux, builds.resolve() / "afdata-linux")
            cmd.builds = cmd.source = cmd.tasks = None
            self.assertEqual(desktop.configure(cmd).selection, cfg.selection)
            with self.assertRaisesRegex(ValueError, "Changed task range"):
                desktop.configure(SimpleNamespace(**dict(vars(cmd), tasks=(3, 12))))
            (builds / "afdata-mac").write_bytes(b"modified")
            with self.assertRaisesRegex(ValueError, "Changed native build"):
                desktop.configure(cmd)
            (cfg.skill / "SKILL.md").write_text("edited")
            with self.assertRaisesRegex(ValueError, "Changed frozen Skill"):
                desktop.configure(cmd)

    def test_probe_freezes_one_platform_model_and_tool_session(self):
        source = self.pilot_source()
        model = list(self.cfg.study["cohorts"]["fixed"]["models"])[1]
        task = self.cfg.study["tasks"][0]
        cmd = SimpleNamespace(directory=self.root / "probe", source=source, mac_base=None, windows_base="base",
                              platform="windows", probe=[model, task], cleanup=False, report=False)
        with runner.exclusive(cmd.directory):
            cfg = desktop.configure(cmd)
            for offline in (False, True):
                args, = list(desktop.arguments(cfg, "windows", smoke=offline))
                row, = args.slots
                self.assertEqual((args.model, row["task"], row["condition"]), (model, task, "required"))
                self.assertEqual(args.runs.parent.name, "model-2")
                self.assertEqual(row["slot"], 2)
                self.assertEqual(billing.Ledger(args, None, "offline").total_limit, Decimal(args.slot_budget_usd))
            with self.assertRaisesRegex(ValueError, "Changed probe scope"):
                desktop.configure(SimpleNamespace(**dict(vars(cmd), probe=[model, "other"])))
            with self.assertRaisesRegex(ValueError, "Changed probe platform"):
                desktop.configure(SimpleNamespace(**dict(vars(cmd), platform="mac", probe=None)))
            resumed = desktop.configure(SimpleNamespace(**dict(vars(cmd), platform="both", probe=None)))
            self.assertEqual(resumed.platforms, ("windows",))
            self.assertEqual(resumed.probe, cfg.probe)
            (cfg.skill / "SKILL.md").write_text("edited")
            with self.assertRaisesRegex(ValueError, "Changed probe Skill"):
                desktop.configure(cmd)

    def test_invalid_key_stops_before_staging_pi(self):
        from urllib.error import HTTPError
        self.cfg.key = self.root / "key"
        cmd = SimpleNamespace(smoke=False)
        rejected = HTTPError("example", 401, "Unauthorized", {}, None)
        with patch.object(desktop, "runtime"), patch.object(desktop, "freeze"), \
             patch.object(billing, "check_inference_key", side_effect=rejected), \
             patch.object(desktop, "prepare_windows") as prepare, patch.object(desktop, "smoke") as smoke:
            with self.assertRaisesRegex(ValueError, "401.*resume"):
                desktop.platform_run(self.cfg, cmd, "windows", 1)
            self.assertTrue(rejected.closed)
            prepare.assert_not_called()
            smoke.assert_not_called()

    def test_probe_reference_is_separate_from_paid_sessions(self):
        from contextlib import nullcontext
        self.cfg.probe = dict(platform="windows", model=next(iter(self.cfg.study["cohorts"]["fixed"]["models"])),
                              task="reports")
        self.cfg.windows_base = "base"
        self.cfg.journal = self.root / "journal"
        (self.root / "windows").mkdir()
        target = desktop.NativeTarget(self.cfg, "windows")
        target.binary.write_bytes(b"test")
        guest = unittest.mock.Mock()
        sample = dict(model="control", cases=[])
        guest.batch.return_value = [sample, dict(sample, execution_mode="audit_cli")]
        with patch.object(windows_bench, "grader", return_value=nullcontext(guest)), \
             patch.object(desktop, "windows_controls"), patch.object(robust_results, "slim_record"), \
             patch.object(robust_results, "check_cases", return_value=True), \
             patch.object(windows_bench, "operations", return_value=["collect"]):
            desktop.probe_control(self.cfg, target)
        requests = guest.batch.call_args.args[0]
        self.assertEqual([(r["model"], r["task"], r["audit"]) for r in requests],
                         [("control", "reports", False), ("control", "reports", True)])
        result = self.root / "windows/probe-control.json"
        self.assertEqual(robust_results.load(result)["operations"], ["collect"])
        self.assertFalse((self.root / "windows/trials.json").exists())

    def test_probe_report_distinguishes_listing_from_content_operations(self):
        self.cfg.probe = dict(platform="windows", model=next(iter(self.cfg.study["cohorts"]["fixed"]["models"])),
                              task="reports")
        self.cfg.version = "sample"
        target = desktop.NativeTarget(self.cfg, "windows")
        row = dict(model=self.cfg.probe["model"], task="reports", condition="required", passed=1, delivered=1,
                   read_skill=1, requests=7, lines=10, seconds=20, output_tokens=2500, operations='["list"]',
                   openrouter_usd=0, byok_estimate_usd=Decimal("0.01"))
        desktop.probe_report(self.cfg, target, [row])
        report = (self.root / "windows-zh.md").read_text(encoding="utf8")
        self.assertIn("仅列路径", report)
        self.assertNotIn("配对费用变化", report)
        self.assertEqual(supplement.operation_label(dict(operations='["collect", "list"]')), "collect、list")
        with self.assertRaisesRegex(ValueError, "exactly one"):
            desktop.probe_report(self.cfg, target, [row, row])

    def test_control_archive_omits_skill_and_api_key(self):
        from io import BytesIO
        from zipfile import ZipFile
        self.cfg.skill.mkdir()
        (self.cfg.skill / "SKILL.md").write_text("demo")
        self.cfg.key = self.root / "private/key"
        for name in ("windows", "mac"):
            args = next(desktop.arguments(self.cfg, name))
            for row in args.slots[:2]:
                with ZipFile(BytesIO(desktop_vm.agent_archive(args, row))) as archive:
                    self.assertEqual(any(n.endswith("SKILL.md") for n in archive.namelist()),
                                     row["condition"] == "required")
                    self.assertEqual("windows_console.cjs" in archive.namelist(), name == "windows")
                    self.assertNotIn(str(self.cfg.key).encode(), archive.read("config.json"))
                    self.assertFalse(any("cases" in n for n in archive.namelist()))

    def test_windows_requires_native_tools_and_normalizes_skill_paths(self):
        args = next(desktop.arguments(self.cfg, "windows"))
        payload = dict(model=args.model, stream=True, tools=[dict(function=dict(name=t)) for t in
                                                            ("read", "edit", "write", "powershell")])
        self.assertEqual(billing.request_body(payload, args)["tools"], payload["tools"])
        payload["tools"][-1]["function"]["name"] = "bash"
        with self.assertRaisesRegex(ValueError, "Unexpected Pi tools"):
            billing.request_body(payload, args)
        observe = native_pi.record_tools(self.root, "example", self.root / "events", args.target.card)
        event = dict(toolCallId="sample", toolName="read")
        observe(dict(event, type="tool_execution_start", args=dict(path=args.target.card.replace("/", "\\"))))
        observe(dict(event, type="tool_execution_end", result=dict(content=[]), isError=False))
        record, = robust_results.records(self.root / "example.jsonl")
        self.assertEqual(record["request"]["path"], "agent/skills/agent-first-data/SKILL.md")

    def test_report_verifies_the_interpreter_and_treatment(self):
        target = desktop.NativeTarget(self.cfg, "mac")
        plan = dict(availability=target.availability, required=target.required, shell=target.shell, pi="demo")
        info = dict(condition="plain", runtime=dict(os="darwin", arch="arm64", shell="/bin/zsh", version="5.9",
                                                    node="test"))
        (self.root / "system.txt").write_text(target.availability)
        trace = self.root / "portable_unix.jsonl"
        native_pi.append(trace, dict(request=dict(op="write")))
        native_pi.append(trace, dict(request=dict(op="bash")))
        self.assertEqual(desktop.evidence(self.root, plan, info)["shell_calls"], 1)
        (self.root / "system.txt").write_text(target.availability + target.required)
        with self.assertRaisesRegex(ValueError, "treatment"):
            desktop.evidence(self.root, plan, info)
        info["runtime"]["shell"] = "/bin/bash"
        with self.assertRaisesRegex(ValueError, "interpreter"):
            desktop.evidence(self.root, plan, info)

    def test_resume_does_not_start_unselected_platform_or_smoke(self):
        robust.save(self.root / "native.json", {})
        (self.root / "windows").mkdir()
        (self.root / "windows/controller.lock").touch()
        cmd = SimpleNamespace(action="resume", full=False, pilot=False, jobs=3, directory=self.root)
        with patch.object(desktop, "execute") as execute:
            with self.assertRaisesRegex(ValueError, "No registered"):
                runner.execute(cmd)
            execute.assert_not_called()
            path = self.root / "mac/model-1/runs"
            path.mkdir(parents=True)
            robust.save(path / "plan.json", {})
            runner.execute(cmd)
            native, = execute.call_args.args
            self.assertEqual((native.platform, native.jobs, native.report), ("mac", 3, False))

    def test_native_summary_keeps_every_charge_but_pairs_only_shared_passes(self):
        def row(task, condition, passed, cost):
            return dict(task=task, condition=condition, passed=passed, total_usd=Decimal(cost), used=1)

        rows = [row("one", "plain", 1, ".02"), row("one", "required", 1, ".01"),
                row("two", "plain", 0, ".05"), row("two", "required", 1, ".03")]
        rows[-1]["listing_only"] = 1
        self.assertEqual(desktop.comparison_line("Zsh", "sample", rows),
                         "| Zsh | sample | 1/2 | 2/2 | 2/2 | 1 | 0.070000 | 0.040000 | 1 | -50.0% |")
        rows[0]["passed"] = 0
        self.assertTrue(desktop.comparison_line("Zsh", "sample", rows).endswith("| 0 | — |"))

    def test_utm_inventory_requires_an_exact_unique_name(self):
        uid = "10000000-2000-3000-4000-500000000001"
        name = "Windows test VM"
        inventory = (f"UUID Status Name\n{uid} stopped  {name}\n"
                     f"10000000-2000-3000-4000-500000000002 running  {name} 2\n").encode()
        with patch.object(utm_guest, "ctl") as ctl, patch.object(utm_guest.time, "sleep"):
            ctl.side_effect = [SimpleNamespace(returncode=1), SimpleNamespace(returncode=0, stdout=inventory),
                               SimpleNamespace(returncode=0, stdout=inventory + inventory)]
            self.assertEqual(utm_guest.identify(name), uid)
            with self.assertRaisesRegex(RuntimeError, "Multiple"):
                utm_guest.identify(name)
            self.assertEqual([call.args for call in ctl.call_args_list], [("list",)] * 3)

    def test_utm_isolation_retries_only_disconnects_on_the_same_clone(self):
        import subprocess
        with patch.object(utm_guest.subprocess, "run") as run, patch.object(utm_guest.time, "sleep"):
            run.side_effect = [subprocess.CalledProcessError(1, [], stderr=b"(-600)"),
                               subprocess.CalledProcessError(1, [], stderr=b"(-609)"), None]
            utm_guest.isolate("vm", "guest")
            self.assertEqual(run.call_count, 3)
            self.assertTrue(all(c.args[0][-2:] == ["vm", "guest"] for c in run.call_args_list))
            run.side_effect = subprocess.CalledProcessError(1, [], stderr=b"Wrong clone")
            with self.assertRaisesRegex(RuntimeError, "Wrong clone"):
                utm_guest.isolate("vm", "guest")
            self.assertEqual(run.call_count, 4)

    def test_utm_read_retry_and_recovery_do_not_repeat_mutations(self):
        name = "afdata-" + "a" * 32
        key = self.root / (name + ".json")
        robust.save(key, dict(name=name, vm="owned"))
        with patch.object(utm_guest, "identify", return_value="owned"), patch.object(utm_guest, "ctl") as ctl, \
             patch.object(utm_guest.time, "sleep"):
            with self.assertRaisesRegex(RuntimeError, "Invalid"):
                utm_guest.recover(self.root, {"owned"})
            ctl.assert_not_called()
            ctl.return_value = SimpleNamespace(returncode=0, stdout=b"started")
            with self.assertRaisesRegex(RuntimeError, "Check test clone"):
                utm_guest.recover(self.root, {"template"})
            self.assertTrue(key.exists())
            ctl.reset_mock()
            ctl.side_effect = [SimpleNamespace(returncode=1), SimpleNamespace(returncode=0, stdout=b"stopped"),
                               SimpleNamespace(returncode=0)]
            utm_guest.recover(self.root, {"template"})
            self.assertEqual([c.args[0] for c in ctl.call_args_list], ["status", "status", "delete"])
            self.assertFalse(key.exists())

    def test_cleanup_protects_template_and_unrelated_guests(self):
        robust.save(self.root / "staging.json", dict(name="afdata-temp", vm="original"))
        self.cfg.windows_base = "template"
        with patch.object(utm_guest, "identify", return_value="original"), patch.object(utm_guest, "ctl") as ctl:
            with self.assertRaisesRegex(ValueError, "protected"):
                desktop.cleanup(self.cfg)
            with self.assertRaisesRegex(RuntimeError, "Check test clone"):
                utm_guest.remove("unrelated", "afdata-temp")
            ctl.assert_not_called()


class SupplementTests(unittest.TestCase):
    def test_windows_prompts_and_bytes(self):
        target = windows_bench.PowerShell
        for task in windows_bench.REFERENCES:
            prompt = target.prompt(task)
            self.assertIn("PowerShell 5.1", prompt)
            self.assertIn("solution.ps1", prompt)
            for text in ("solution.sh", "afdata", "/bin/bash", "Return Bash"):
                self.assertNotIn(text, prompt)
        self.assertNotIn("afdata", target.availability)
        self.assertIn("MUST use afdata in solution.ps1", target.required)
        sample = "Write-Output '茶'".encode()
        self.assertEqual(target.encode(sample), BOM_UTF8 + sample)
        self.assertEqual(target.encode(BOM_UTF8 + sample), BOM_UTF8 + sample)

    def test_windows_matching_rotates_pairs_in_both_arms(self):
        data = [dict(task="a", condition="plain", passed=1), dict(task="a", condition="required", passed=1),
                dict(task="b", condition="required", passed=1), dict(task="b", condition="plain", passed=0),
                dict(task="c", condition="plain", passed=1), dict(task="c", condition="required", passed=0)]
        shared, gains, losses = supplement.comparisons(data, "passed")
        self.assertEqual((len(shared), gains, losses), (1, ["b"], ["c"]))
        with self.assertRaisesRegex(ValueError, "Unpaired"):
            supplement.comparisons(data[:-1], "passed")

    def test_report_keeps_charges_for_failures_and_nonusers(self):
        base = dict(task="one", passed=0, delivered=1, saved=0, lines=3, requests=1,
                    total_usd=Decimal("0.038"), tokens=100, output_tokens=50, seconds=1,
                    repairs=0, used=0, read_skill=0, damage=0, exception=0, operations=None,
                    failures=1, first_failure="false_success", first_case="simple")
        rows = [dict(base, condition="plain"), dict(base, condition="required", exception=1)]
        report = "\n".join(supplement.windows_section(rows, "model"))
        self.assertEqual(sum(line.endswith("0.038000 |") for line in report.splitlines()), 2)
        self.assertNotIn("每题平均", report)
        self.assertIn("例外", report)
        self.assertIn("false_success", report)
        rows[1].update(used=1, read_skill=1, delivered=0, exception=0, operations='["list"]')
        incomplete = supplement.windows_section(rows, "model")
        self.assertIn("| PowerShell + afdata | 0/1 | 0/1 | 0/1 | 1/1 | 1/1 | 0/1 | 0 | 0.038000 |", incomplete)
        for item in rows:
            item.update(delivered=1, passed=1, saved=1, first_failure=None, failures=0)
        self.assertIn("每题平均", "\n".join(supplement.windows_section(rows, "model")))
        with self.assertRaisesRegex(ValueError, "Duplicate"):
            supplement.comparisons(rows + rows, "passed")

    def test_utm_never_starts_a_live_template(self):
        with patch.object(utm_guest, "status", return_value="started"), patch.object(utm_guest, "ctl") as cmd:
            with self.assertRaisesRegex(RuntimeError, "stopped"), utm_guest.clone("base"):
                self.fail()
            cmd.assert_not_called()

    def test_utm_clone_cleanup_after_failure(self):
        with patch.object(utm_guest, "status", return_value="stopped"), \
             patch.object(utm_guest, "ctl", return_value=SimpleNamespace(returncode=0)) as cmd, \
             patch.object(utm_guest, "identify", side_effect=lambda name: "source" if name == "base" else "copy"), \
             patch.object(utm_guest.subprocess, "run"):
            with self.assertRaisesRegex(RuntimeError, "intentional"), utm_guest.clone("base") as vm:
                self.assertEqual(vm, "copy")
                raise RuntimeError("intentional")
            cmd.assert_called_with("delete", "copy", timeout=180)

    def test_windows_public_feedback_counts_only_real_operations(self):
        args = SimpleNamespace(model="example")
        target = windows_bench.PowerShell(HERE, unittest.mock.Mock())
        for op, code, expected in [("discovery", 0, False), ("other", 0, False), ("collect", 1, False),
                                    ("replace", 0, True)]:
            case = dict(verdict="pass", runs=[dict(calls=[dict(operation=op, status=code)])])
            target.guest.batch.return_value = [dict(cases=[case])]
            failure, ops, reason = target.review(args, "replace", "portable_afdata", b"exit 0", "")
            self.assertEqual((failure is None, bool(ops), reason), (expected, expected, None))
            request, = target.guest.batch.call_args.args[0]
            self.assertTrue(request["public"] and request["audit"])

    def test_public_error_feedback_redacts_guest_output(self):
        guest = unittest.mock.Mock()
        case = dict(verdict="refused", exit_code=1, name="public",
                    output=r"At C:\Temp\candidate.ps1:2 char:5 SECRET", runs=[dict(name="initial")])
        guest.batch.return_value = [dict(cases=[case])]
        for enabled in (True, False):
            target = windows_bench.PowerShell(HERE, guest, error_lines=enabled)
            failure, _, _ = target.review(SimpleNamespace(model="sample"), "reports", "portable_unix",
                                          b"param($Root)\nthrow 1", "")
            self.assertEqual('"line": 2' in failure, enabled)
            self.assertNotIn("SECRET", failure)
            self.assertNotIn("Temp", failure)
            self.assertEqual(guest.batch.call_args.args[0][0]["trace"], enabled)

    def test_public_fixture_encoding(self):
        from windows_worker import public_cases
        for task in windows_bench.REFERENCES:
            cases = list(public_cases(task))
            self.assertTrue(any(c.after is None for _, c in cases))
            self.assertTrue(any(c.after is not None for _, c in cases))
            self.assertTrue(all(isinstance(v, bytes) for _, c in cases for v in c.before.values()))


if __name__ == "__main__":
    unittest.main()
