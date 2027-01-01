"""Focused regression tests, run only by guest test entry points."""

import os
from pathlib import Path
import tempfile
import unittest

from delivery import diagnose, select, prepare


@unittest.skipUnless(os.name == "posix", "Bash delivery")
class Delivery(unittest.TestCase):
    def setUp(self):
        self.binary = os.environ["AFDATA_BIN"]

    def check(self, body, rule=None):
        issues = diagnose(self.binary, "minimal", body.encode())
        if rule:
            self.assertIn(rule, [i["rule_id"] for i in issues], issues)
        else:
            self.assertEqual(issues, [])

    def test_01_syntax(self):
        for arm in ("guide", "minimal"):
            for body in (b"if true; then", b"echo \"missing"):
                self.assertEqual(diagnose(self.binary, arm, body)[0]["rule_id"], "bash_syntax")

    def test_02_invalid_bytes(self):
        for arm in ("guide", "minimal"):
            for body in (b"", b"\0", b"\xff", b"echo x\r\n"):
                self.assertTrue(diagnose(self.binary, arm, body))

    def test_03_quoted_command(self):
        self.check('"afdata" get data /a')
        self.check('afdata get data /a; "tr" x y', "forbidden_command")
        self.check('afdata get data /a; echo "tr"')

    def test_04_path(self):
        self.check('afdata get data /a; /usr/bin/grep foo', "forbidden_command")
        self.check('afdata get data /a; echo /usr/bin/grep')

    def test_05_assignments(self):
        self.check('LANG=C X="$x" afdata test bogus "$f"', "afdata_invocation")
        self.check('afdata get data /a; LANG=C tr a b', "forbidden_command")
        self.check('afdata get data /a; label="tr"')

    def test_06_dispatch(self):
        self.check('command afdata get data /a')
        self.check('exec afdata bogus "$f"', 'afdata_invocation')
        self.check('afdata get data /a; command -v tr')
        self.check('afdata get data /a; command tr a b', "forbidden_command")

    def test_07_dispatch_end_options(self):
        self.check('command -- afdata get data /a')
        self.check('afdata get data /a; command -- sed s/a/b/', 'forbidden_command')

    def test_08_redirection(self):
        self.check('>out afdata get data /a')
        self.check('afdata get data /a; <input grep pattern', 'forbidden_command')
        self.check('afdata get data /a >tr')
        self.check('afdata get data /a 2>&1')

    def test_09_descriptors(self):
        self.check('2>errors afdata get data /a')
        self.check('2>&1 afdata test bogus "$f"', 'afdata_invocation')
        self.check('afdata get data /a; 3<input tr a b', 'forbidden_command')

    def test_10_process_substitution(self):
        self.check('while read -r x; do :; done < <(afdata get data /a)')
        self.check('afdata get data /a; cat <(tr a b)', 'forbidden_command')
        self.check('afdata get data /a; echo <(afdata bogus "$x")', 'afdata_invocation')

    def test_11_depth(self):
        import preflight
        for body in ("cat <(" * 110 + "true" + ")" * 110, "cat <(true"):
            self.assertTrue(preflight.violations(self.binary, "bash", ("afdata get data /a; " + body).encode()))

    def test_12_functions(self):
        self.check('afdata_test() { :; }; afdata get data /a')
        self.check('function f { afdata test bad "$1"; }', "afdata_invocation")
        self.check('tr() { :; }; afdata get data /a')

    def test_13_portability(self):
        self.check('afdata get data /a; "mapfile" lines', "bash_version")
        self.check('afdata get data /a; echo "mapfile"')

    def test_14_standard_path(self):
        self.check('afdata get data /a; command -p -- grep a', 'forbidden_command')
        self.check('command -p -v tr; afdata get data /a')

    def test_15_joint_probes(self):
        from fixtures import Case
        from run import environment, invoke
        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp)
            blocked = {"tr": []}
            env = environment(work, self.binary, minimal=True, blocked=blocked, audit_cli=True)
            tree = work / "root"
            tree.mkdir()
            for body, reason in [
                ("afdata bogus 2>/dev/null || true", "cli_misuse"),
                ("tr x y 2>/dev/null; exit 0", "tool_denied"),
                ("afdata emit result ok", "pass"),
            ]:
                r = invoke(Case("probe", {}, {}), ["/bin/bash", "-c", body],
                           env, tree, work, 10, blocked, True)
                self.assertEqual(r["verdict"], reason, r)

    def test_16_revision_budget(self):
        bad, good = b"if true", b"true"
        self.assertEqual(len(select(self.binary, "guide", [bad, good])), 2)
        for versions in ([bad, bad], [good, bad], [bad, b"if", b"case", good]):
            with self.assertRaises(ValueError):
                select(self.binary, "guide", versions)

    def test_17_freeze(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            file = folder / "script.sh"
            file.write_bytes(b"true")
            row = dict(task="routing", model="sample", arm="guide", repetition=1,
                       delivery="check", script="x.sh")
            receipt, source = prepare(row, folder, self.binary)
            self.assertIsNone(source)
            row.update(delivery="run", freeze=receipt["receipt"])
            self.assertEqual(prepare(row, folder, self.binary)[1], b"true")
            with self.assertRaises(ValueError):
                prepare(dict(row, task="quorum"), folder, self.binary)
            file.write_bytes(b"false")
            with self.assertRaises(ValueError):
                prepare(row, folder, self.binary)

    def test_18_severity(self):
        from delivery import summarize_delivery
        from unittest.mock import patch
        bad = dict(verdict="false_success", changed=True, exit_code=0)
        timeout = dict(verdict="timeout", changed=False, exit_code=None)
        with patch("assess.inspect_trial", return_value=({}, ["failure"], ())):
            totals = summarize_delivery(dict(phase="run", delivered=True, cases=[
                dict(runs=[dict(verdict="pass", changed=True, exit_code=0), bad]), timeout]))
        self.assertEqual(totals["wrong_with_changes"], 1)
        self.assertEqual(totals["invocations"], 3)
        self.assertEqual(totals["timeouts"], 1)

    def test_19_batch_identity(self):
        from delivery import run_batch, summarize_delivery
        row = dict(task="routing", model="sample", arm="guide", repetition=1)
        with self.assertRaises(ValueError):
            list(run_batch([row, row], self.binary))
        with self.assertRaises(ValueError):
            summarize_delivery(dict(phase="check"))
        self.assertFalse(summarize_delivery(dict(phase="run", delivered=False)))

    def test_20_no_execution_before_freeze(self):
        from delivery import run_batch
        from unittest.mock import patch
        row = dict(task="routing", model="sample", arm="guide", repetition=1,
                   script="job.sh", delivery="check")
        with patch("pathlib.Path.read_bytes", return_value=b"exit 0"), patch("run.grade") as grade:
            feedback, = run_batch([row], self.binary)
            ready = dict(row, delivery="run", freeze=feedback["receipt"])
            with self.assertRaises(ValueError):
                list(run_batch([ready, dict(ready, repetition=2)], self.binary))
            grade.assert_not_called()

    def test_21_hybrid_has_only_one_extra_program(self):
        from run import environment, prompt
        from tasks import TASKS
        from paired import TASKS as JOBS, PAIRS
        import shutil

        for python in (False, True):
            with tempfile.TemporaryDirectory() as tmp:
                env = environment(Path(tmp), self.binary, minimal=True, python=python)
                self.assertEqual(bool(shutil.which("python3", path=env["PATH"])), python)
                self.assertEqual(set(os.listdir(env["PATH"])), {"afdata", "python3"} if python else {"afdata"})
                self.assertEqual(bool(shutil.which("cp", path=env["PATH"])), False)
        for task in JOBS:
            name = task.__name__
            d = prompt(name, "bash", "minimal")
            e = prompt(name, "bash", "hybrid")
            self.assertEqual(d, e.replace(" and python3 as the only programs", " as the only programs", 1))
            b = prompt(name, "bash", "optional")
            c = prompt(name, "bash", "required")
            self.assertEqual(b.replace("You may use afdata.", "Use afdata for supported operations."), c)
            cases = {case.name: case for case in TASKS[name]()}
            for left, right in PAIRS[name]:
                self.assertIsNotNone(cases[left].after)
                self.assertNotEqual(cases[left].before | {"dirs": cases[left].directories},
                                    cases[right].before | {"dirs": cases[right].directories})
        source = b"python3 - <<'PY'\nimport subprocess\nsubprocess.run(['afdata','--version'])\nPY\n"
        for arm in ("optional", "required", "hybrid"):
            self.assertFalse(diagnose(self.binary, arm, source))
        self.assertTrue(diagnose(self.binary, "minimal", source))

    def test_22_joint_repairs_and_platform_regression(self):
        import joint
        row = dict(model="local", task="revise", arm="hybrid", repetition=1,
                   feedback="public", script="a.sh", delivery="check")

        def merge(r, version, first, second):
            common = {k: r[k] for k in joint.FIELDS}
            common.update(phase="check", prompt_sha256="prompt", script_sha256=version,
                          prior=joint.receipt(r.get("history", [])), environment={})
            linux = dict(common, platform="linux", issues=first)
            darwin = dict(common, platform="darwin", issues=second)
            return next(joint.merge([r], [linux], [darwin]))

        a = merge(row, "a", [], ["mac"])
        self.assertFalse(joint.accepted(a["history"][-1]))
        b = merge(joint.revise(a, "b.sh"), "b", ["regression"], [])
        c = merge(joint.revise(b, "c.sh"), "c", [], [])
        self.assertTrue(joint.accepted(c["history"][-1]))
        self.assertEqual(len(c["history"]), 3)
        both = merge(row, "a", [378], [421])
        self.assertEqual(both["history"][0]["darwin"]["issues"], [421])
        self.assertEqual(both["history"][0]["linux"]["issues"], [378])
        with self.assertRaises(ValueError):
            joint.revise(merge(row, "clean", [], []), "x.sh")
        with self.assertRaises(ValueError):
            merge(joint.revise(a, "a.sh"), "a", [], [])
        with self.assertRaises(ValueError):
            joint.verify(row, c["history"][1:])
        with self.assertRaises(ValueError):
            joint.verify(row, [{"linux": a["history"][0]["linux"]}])
        with self.assertRaises(ValueError):
            joint.revise(dict(a, freeze="other"), "b.sh")

    def test_23_public_is_one_step_and_audit_is_separate(self):
        import joint
        from run import grade
        from paired_refs import BASH
        with tempfile.TemporaryDirectory() as tmp:
            script = Path(tmp) / "test.sh"
            script.write_text(BASH["revise"])
            args = ("revise", script, "required", "tester", 1, self.binary)
            first = grade(*args, public=True)["cases"]
            self.assertEqual(len(first), 1)
            self.assertEqual(first[0]["verdict"], "pass")
            self.assertNotIn("runs", first[0])
            self.assertNotIn("calls", first[0])
            audit = grade(*args, public=True, audit_cli=True)["cases"][0]
            self.assertEqual(audit["calls"], [{"operation": "replace", "status": 0}])
            self.assertNotIn("canary", str(audit))
        self.assertEqual(joint.inspect_python(b"exec python3 - \"$@\" <<'PY'\nif :\nPY\n"),
                         [{"rule_id": "python_syntax", "line": 2}])
        self.assertFalse(joint.inspect_python(b"python3 - <<'PY'\npass\nPY\n"))

    def test_24_refusal_is_not_a_successful_pair(self):
        from delivery import summarize_delivery
        from run import grade
        with tempfile.TemporaryDirectory() as tmp:
            script = Path(tmp) / "test.sh"
            script.write_text("exit 1\n")
            trial = grade("revise", script, "guide", "refuse", 1, self.binary)
            scores = summarize_delivery(dict(trial, phase="run", delivered=True))
            self.assertGreater(scores["reject_passed"], 0)
            self.assertEqual(scores["pairs_passed"], 0)
            self.assertEqual(scores["complete"], 0)
            self.assertEqual(scores["write_passed"], 0)

    def test_25_runtime_help_for_a_dynamic_operand(self):
        import joint
        from run import grade
        with tempfile.TemporaryDirectory() as tmp:
            script = Path(tmp) / "job.sh"
            script.write_text('src="$1/bundle/index.txt"\nafdata file copy "$src" --to "$1/shelf/index.txt"\n')
            args = ("distribute", script, "minimal", "test", 1, self.binary)
            public = grade(*args, public=True)["cases"][0]
            probe = grade(*args, public=True, audit_cli=True)["cases"][0]
            detail = joint.public_failure(script.read_bytes(), public, probe, self.binary)[0]
            self.assertEqual(detail["command_path"], "afdata file copy")
            self.assertIn("<SRC> <DST>", detail["usage"])
            self.assertEqual(detail["cli_errors"], {"cli_unknown_argument": 1})
            self.assertNotIn("index.txt", str(detail))

    def test_26_joint_checks_bind_the_prompt_and_platform(self):
        import joint
        import sys
        from unittest.mock import patch
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            (folder / "script.sh").write_bytes(b"exit 0")
            row = dict(model="tester", task="revise", arm="guide", repetition=1,
                       script="x.sh", feedback="static", delivery="check")
            with patch.object(sys, "platform", "linux"):
                info, _, _ = joint.prepare(row, folder, {})
                first = dict(info, issues=[], prior=joint.receipt([]))
                frozen, = joint.merge([row], [first], [dict(first, platform="darwin")])
                joint.prepare(frozen, folder, {})
                with self.assertRaises(ValueError):
                    joint.prepare(frozen, folder, {"changed": True})
                with self.assertRaises(ValueError):
                    joint.prepare(dict(frozen, task="catalog"), folder, {})
                (folder / "script.sh").write_bytes(b"exit 1")
                with self.assertRaises(ValueError):
                    joint.prepare(frozen, folder, {})

    def test_27_controller_never_selects_an_answer_after_acceptance(self):
        import campaign
        import json
        import joint

        with tempfile.TemporaryDirectory() as tmp:
            directory = Path(tmp)
            source = b"exit 1"
            digest = joint.sha(source)
            job = dict(id="job000", task="revise", route="engine", arm="guide", card="current",
                       repetition=1, prompt="public", prompt_sha256=joint.sha(b"public"))
            plan = dict(jobs=[job])
            (directory / "job000.sh").write_bytes(source)
            (directory / "job000.json").write_text(json.dumps(dict(id=job["id"], script_sha256=digest,
                                                          prompt_sha256=job["prompt_sha256"])))
            self.assertFalse(campaign.submit(directory, plan, {"job000": "withheld"}, "public", {}))
            with self.assertRaises(ValueError):
                campaign.submit(directory, plan, {}, "public", {})
            row, = campaign.submit(directory, plan, {"job000": digest}, "public", {})
            info = dict(row, phase="check", environment={}, prompt_sha256=job["prompt_sha256"],
                        script_sha256=digest, prior=joint.receipt([]), issues=[])
            a = dict(info, platform="linux")
            b = dict(info, platform="darwin")
            frozen = joint.index(list(joint.merge([row], [a], [b])))
            self.assertEqual(campaign.revisions(directory, plan, frozen, "public")["jobs"], [])
            b["issues"] = [{"rule_id": "public_example", "exit_code": 1}]
            frozen = joint.index(list(joint.merge([row], [a], [b])))
            repair, = campaign.revisions(directory, plan, frozen, "public")["jobs"]
            self.assertIn("darwin", repair["prompt"])
            self.assertIn("linux", repair["prompt"])
            self.assertIn("exit 1", repair["prompt"])
            self.assertEqual(repair["route"], job["route"])
            self.assertEqual(repair["id"], "job000r1")
            (directory / "job000r1.sh").write_bytes(source)
            (directory / "job000r1.json").write_text(json.dumps(dict(
                id=repair["id"], script_sha256=digest, prompt_sha256=repair["prompt_sha256"])))
            self.assertFalse(campaign.submit(directory, dict(jobs=[repair]),
                                             {repair["id"]: digest}, "public", frozen))

    def test_28_audit_cannot_count_a_version_probe_or_failed_copy_as_a_write(self):
        from paired_evidence import audit_counts

        step = dict(verdict="pass", changed=True, requires_change=True,
                    calls=[dict(operation="discovery", status=0),
                           dict(operation="batch_copy", status=1)])
        trial = dict(task="distribute", audit=dict(cases=[step]))
        self.assertEqual(audit_counts(trial)["audit_target_on_write"], 0)
        step["calls"].append(dict(operation="batch_copy", status=0))
        self.assertEqual(audit_counts(trial)["audit_target_on_write"], 1)
        step["calls"].append(dict(operation="copy", status=0))
        self.assertEqual(audit_counts(trial)["audit_target_on_write"], 1)
        step["verdict"] = "false_success"
        self.assertEqual(audit_counts(trial)["audit_target_on_write"], 0)

    def test_document_write_coverage_requires_a_successful_document_operation(self):
        from paired_evidence import audit_counts

        calls = [dict(operation=name, status=0) for name in ("type", "read", "replace")]
        write = dict(verdict="pass", changed=True, requires_change=True, calls=calls)
        trial = dict(task="matrix", cases=[write, dict(write, requires_change=False)])
        self.assertEqual(audit_counts(trial)["audit_write_steps"], 1)
        self.assertEqual(audit_counts(trial)["audit_write_calls"], 3)
        self.assertEqual(audit_counts(trial)["audit_target_on_write"], 0)
        calls.append(dict(operation="set", status=1))
        self.assertEqual(audit_counts(trial)["audit_target_on_write"], 0)
        calls.append(dict(operation="edit", status=0))
        self.assertEqual(audit_counts(trial)["audit_target_on_write"], 1)
        self.assertEqual(audit_counts(trial)["audit_single_call_writes"], 0)
        calls[:] = [dict(operation="set", status=0)]
        self.assertEqual(audit_counts(trial)["audit_single_call_writes"], 1)
        self.assertEqual(audit_counts(trial)["audit_write_calls"], 1)
        calls[0]["status"] = 1
        self.assertEqual(audit_counts(trial)["audit_single_call_writes"], 0)
        calls[0]["status"] = 0
        write.update(verdict="cli_misuse", task_verdict="pass")
        self.assertEqual(audit_counts(trial)["audit_target_on_write"], 0)
        self.assertEqual(audit_counts(trial)["audit_single_call_writes"], 0)

    def test_missing_audit_is_not_a_measurement_of_no_use(self):
        from paired_evidence import audit_counts

        step = dict(verdict="blocked", changed=False, requires_change=True)
        trial = dict(task="matrix", cases=[step])
        counts = audit_counts(trial)
        self.assertEqual(counts["audit_target_on_write"], 0)
        self.assertEqual(counts["audit_write_steps"], 1)
        step.update(verdict="pass", changed=True)
        with self.assertRaises(KeyError):
            audit_counts(trial)
        step["calls"] = [dict(operation="plan_apply", status=0)]
        self.assertEqual(audit_counts(trial)["audit_target_on_write"], 1)

    def test_coverage_is_joint_and_distinguishes_unmeasured_runs(self):
        from joint_report import target_coverage

        full = dict(audit_write_steps="2", audit_target_on_write="2")
        self.assertTrue(target_coverage(full, full))
        self.assertFalse(target_coverage(full, dict(full, audit_target_on_write="1")))
        self.assertIsNone(target_coverage({}, full))
        self.assertIsNone(target_coverage(dict(full, audit_target_on_write=""), full))
        with self.assertRaises(ValueError):
            target_coverage(dict(full, audit_target_on_write="3"), full)

    def test_29_audit_identifies_the_operation_wrapped_by_the_bash_kit(self):
        from paired_refs import BASH, KIT
        from run import grade

        with tempfile.TemporaryDirectory() as tmp:
            script = Path(tmp) / "test.sh"
            script.write_text(KIT + BASH["revise"].replace("afdata text", "afdata_run_or_exit text"))
            trial = grade("revise", script, "minimal", "tester", 1, self.binary, public=True, audit_cli=True)
            case, = trial["cases"]
            self.assertEqual(case["verdict"], "pass")
            self.assertIn({"operation": "replace", "status": 0}, case["calls"])
            self.assertNotIn("message.txt", str(case["calls"]))

    def test_30_independent_probe_matches_both_prompt_and_binary(self):
        from paired_evidence import attach_probes
        import json

        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "records"
            trial = dict(model="engine", arm="hybrid", task="revise", repetition=1, platform="linux",
                         prompt_sha256="prompt", script_sha256="script", binary_sha256="installed",
                         cases=[dict(name="once")], delivered=True, environment=dict(os="guest"))
            probe = dict(trial, guest_os="guest", execution_mode="audited_denial")
            path.write_text(json.dumps(dict(probe, prompt_sha256="changed")))
            with self.assertRaises(ValueError):
                attach_probes({0: trial}, path)
            path.write_text(json.dumps(probe))
            attach_probes({0: trial}, path)
            self.assertEqual(trial["audit"], probe)

    def test_31_no_python_in_the_paired_environments(self):
        import profiles
        from run import environment, grade, prompt
        from tasks import TASKS

        for arm in profiles.DEFAULT_ARMS:
            with self.subTest(arm=arm), tempfile.TemporaryDirectory() as tmp:
                tool = None if arm == "unix" else self.binary
                env = environment(Path(tmp), tool, unix=arm in profiles.UNIX_ARMS, minimal=arm == "afdata_only")
                commands = set(profiles.UNIX_TOOLS) if arm in profiles.UNIX_ARMS else set()
                if tool:
                    commands.add("afdata")
                self.assertEqual(set(os.listdir(env["PATH"])), commands)
                for task in TASKS:
                    message = prompt(task, "bash", arm)
                    self.assertIn("Python is unavailable", message)
                    self.assertNotIn("standard system utilities", message)
                    self.assertEqual("afdata" in message, bool(tool))
                for command in (b"python", b"python3", b"/usr/bin/python3", b"command -p python3"):
                    issues = diagnose(self.binary, arm, command + b" --version")
                    self.assertIn("forbidden_command", [i["rule_id"] for i in issues])
                script = Path(tmp) / "job.sh"
                script.write_text("/usr/bin/python3 --version\n")
                record = grade("revise", script, arm, "control", 1, self.binary, public=True)
                self.assertEqual(record["blocked"], "preflight")
                self.assertTrue(all(c["verdict"] == "blocked" for c in record["cases"]))
        for arm in profiles.UNIX_ARMS:
            self.assertFalse(diagnose(self.binary, arm, b"grep -q name file"))
        self.assertTrue(diagnose(self.binary, "unix", b"afdata --version"))

    def test_32_all_tasks_have_independent_public_feedback(self):
        import paired
        from paired_refs import bash_references
        from tasks import TASKS

        self.assertEqual(set(paired.INVALID), set(TASKS))
        self.assertEqual(set(bash_references()), set(TASKS))
        for task, generate in TASKS.items():
            first, invalid = paired.public_cases(task)
            self.assertTrue(first.after)
            self.assertEqual(len(first.steps), 1)
            self.assertIsNone(invalid.after)
            for sample in (first, invalid):
                self.assertFalse(any((c.before, c.args, c.directories) ==
                                     (sample.before, sample.args, sample.directories) for c in generate()), task)

    def test_33_public_replay_and_refusal_must_also_pass(self):
        from joint import public_issues
        from paired_refs import BASH
        from run import grade

        with tempfile.TemporaryDirectory() as tmp:
            script = Path(tmp) / "test.sh"
            script.write_text(BASH["revise"] + "exit 0\n")

            def score(path, **options):
                return grade("revise", path, "unix_optional", "tester", 1, self.binary, **options)

            issues = public_issues(script.read_bytes(), "revise", "unix_optional", score, script, self.binary)
            self.assertEqual([i["example"] for i in issues], ["repeat", "invalid"])
            self.assertTrue(all(i["expect"] == "reject unchanged" for i in issues))
            self.assertNotIn("no_second_match", str(issues))
            self.assertTrue(all("message.txt" in i["files"] for i in issues))

    def test_34_ten_attempts_preserve_the_conversation_and_stop_at_budget(self):
        import campaign
        import joint

        job = dict(id="job000", task="copy", route="engine", arm="unix", card="current",
                   repetition=1, prompt="question", prompt_sha256=joint.sha(b"question"))
        row = dict(campaign.identity(job, "public"), delivery="check", script="job000.sh")
        with tempfile.TemporaryDirectory() as tmp:
            directory = Path(tmp)
            for attempt in range(1, 11):
                source = "exit " + str(attempt)
                name = (row.get("repairs") or [row["script"]])[-1]
                (directory / name).write_text(source)
                check = dict(campaign.identity(job, "public"), phase="check", environment={},
                             script_sha256=joint.sha(source.encode()), prompt_sha256=job["prompt_sha256"],
                             prior=joint.receipt(row.get("history", [])), issues=[dict(rule_id="bad")])
                merged, = joint.merge([row], [dict(check, platform="linux")], [dict(check, platform="darwin")])
                revised = campaign.revisions(directory, dict(jobs=[job]), joint.index([merged]), "public")["jobs"]
                if attempt == 10:
                    self.assertFalse(revised)
                    with self.assertRaises(ValueError):
                        joint.revise(merged, "extra.sh")
                    break
                edit, = revised
                self.assertEqual(edit["route"], "engine")
                self.assertEqual(edit["id"], "job000r" + str(attempt))
                messages = edit["messages"]
                self.assertEqual(joint.receipt(messages), edit["prompt_sha256"])
                self.assertEqual(len(messages), 2 * attempt + 1)
                self.assertEqual(messages[1], dict(role="assistant", content="exit 1"))
                self.assertEqual(messages[-2], dict(role="assistant", content=source))
                self.assertIn("darwin", messages[-1]["content"])
                self.assertIn("linux", messages[-1]["content"])
                row = joint.revise(merged, edit["id"] + ".sh")

    def test_35_portable_unix_file_references(self):
        from run import grade
        from unix_refs import SCRIPTS

        with tempfile.TemporaryDirectory() as tmp:
            script = Path(tmp) / "test.sh"
            for task, body in SCRIPTS.items():
                with self.subTest(task=task):
                    script.write_text("#!/bin/bash\n" + body)
                    self.assertEqual(diagnose(self.binary, "unix", script.read_bytes()), [])
                    for public in (True, False):
                        trial = grade(task, script, "unix", "control", 1, self.binary, public=public)
                        self.assertIsNone(trial["binary_sha256"])
                        failed = [r for r in trial["cases"] if r["verdict"] != "pass"]
                        self.assertFalse(failed)

    def test_36_joint_summary_counts_each_script_and_each_cost_once(self):
        from joint_report import paired, report

        rows = []
        for task in ("copy", "reports"):
            for arm in ("unix", "unix_optional"):
                for platform in ("linux", "darwin"):
                    passed = task == "copy" or (arm == "unix_optional" and platform == "linux")
                    rows.append(dict(platform=platform, slot=task + arm, task=task, arm=arm,
                                     card="current", repetition="1", route="engine", first_gate="0",
                                     delivered="1", status="delivered", complete=str(int(passed)),
                                     first_complete="0", attempts="3", total_input="10", total_output="2",
                                     wrong_with_changes=str(int(not passed)), reported_cost="0.01"))
        for totals in report(paired(rows), "unix"):
            self.assertEqual(totals["scheduled"], 2)
            self.assertEqual(totals["complete"], 1)
            self.assertEqual(totals["wrong_write"], 1)
            self.assertEqual(totals["attempts"], 6)
            self.assertEqual(totals["tokens"], 24)
            self.assertEqual(totals["reported_cost"], 0.02)
            self.assertEqual(totals["by_attempt"], {1: 0, 3: 1, 5: 1, 10: 1})
            self.assertEqual(totals["gate_by_attempt"], {1: 0, 3: 2, 5: 2, 10: 2})
        for broken in (rows[:-1], rows[:-2], rows + rows[:1], [*rows[:-1], dict(rows[-1], freeze="wrong")],
                       [dict(r, first_gate="1") for r in rows], [dict(r, status="rejected") for r in rows]):
            with self.assertRaises(ValueError):
                paired(broken)

    def test_37_mixed_batches_keep_the_last_verified_script(self):
        from combine_checks import combine
        import joint

        row = dict(task="copy", arm="unix", model="engine", repetition=1,
                   feedback="public", delivery="check", script="first.sh")

        def checked(r, digest, issues):
            check = dict(r, phase="check", environment={}, prompt_sha256="prompt",
                         script_sha256=digest, prior=joint.receipt(r.get("history", [])), issues=issues)
            return next(joint.merge([r], [dict(check, platform="linux")], [dict(check, platform="darwin")]))

        first = checked(row, "a", [dict(rule_id="bash_syntax")])
        later = checked(joint.revise(first, "second.sh"), "b", [])
        other = checked(dict(row, model="different"), "c", [])
        self.assertEqual(list(combine([[later], [first, other]])), [later, other])
        for batches in ([[first], [first]], [[later]], [[first], [dict(later, script="wrong.sh")]]):
            with self.assertRaises(ValueError):
                list(combine(batches))

    def test_38_review_inventory_does_not_dispatch_commands(self):
        import json
        import review_source
        from unittest.mock import patch

        def span(start, end):
            return dict(Pos=dict(Offset=start), End=dict(Offset=end))

        ast = dict(Type="CallExpr", Args=[span(0, 4), span(5, 7)],
                   Redirs=[dict(Op=">", Word=span(10, 13))])
        with patch("review_source.subprocess.run") as parse:
            parse.return_value.returncode = 0
            parse.return_value.stdout = json.dumps(ast).encode()
            data = review_source.inventory(b"echo ok > out")
            self.assertEqual(data["commands"], [["echo", "ok"]])
            self.assertEqual(data["redirects"], [[">", "out"]])
            self.assertEqual(parse.call_count, 1)
            self.assertEqual(parse.call_args[0][0][0], "shfmt")

    def test_39_unreadable_output_fails_only_its_case(self):
        from unittest.mock import patch
        from run import Case, snapshot, verdict

        with tempfile.TemporaryDirectory() as work:
            root = Path(work)
            (root / "report").write_bytes(b"ok")
            before = snapshot(root)
            good = Case("write", {}, {"report": b"ok"})
            invalid = Case("reject", {"report": b"ok"}, None)
            for method in ("read_bytes", "iterdir", "lstat"):
                with self.subTest(method=method), patch.object(Path, method, side_effect=PermissionError):
                    with self.assertRaises(PermissionError):
                        snapshot(root)
                    actual = snapshot(root, after_execution=True)
                    self.assertIn("unreadable", actual.values())
                    self.assertEqual(verdict(good, 0, before, actual), "false_success")
                    self.assertEqual(verdict(invalid, 1, before, actual), "damage")
                self.assertEqual(verdict(good, 0, before, snapshot(root, after_execution=True)), "pass")
