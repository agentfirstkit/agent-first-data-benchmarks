"""Offline checks. Only reviewed reference programs run in the test suite."""

import os
import tempfile
import unittest
from pathlib import Path

from pipelines import DISPATCH, PAGES
from run import compare, grade, prompt, review_replays, snapshot, summarize, verdict
from tasks import DIAGNOSTICS, TASKS

MIGRATE = {
    "bash": """afdata assert equals "$1/config.json" /mode --equals-text=local || exit $?
afdata text replace "$1/docs/quick start.md" --old=--color=auto --new=--color=always --count 1
""",
    "powershell": """param([string]$Root)
afdata assert equals "$Root/config.json" /mode --equals-text=local
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
afdata text replace "$Root/docs/quick start.md" --old=--color=auto --new=--color=always --count 1
exit $LASTEXITCODE
""",
}

RELEASE_NOTE = {
    "bash": """afdata edit "$1/package.json" --expect /private --equals-json true --require-type string --set /version --text "$2"
""",
    "powershell": """param([string]$Root,[string]$Version)
afdata edit "$Root/package.json" --expect /private --equals-json true --require-type string --set /version --text $Version
exit $LASTEXITCODE
""",
}

UPDATE = {
    "bash": """cd "$1" || exit 1
afdata plan apply --file app.json --file lib.json --set /version --require-type string --text "$2"
""",
    "powershell": """param([string]$Root,[string]$Version)
Set-Location -LiteralPath $Root -ErrorAction Stop
afdata plan apply --file app.json --file lib.json --set /version --require-type string --text $Version
exit $LASTEXITCODE
""",
}

PROMOTE = {
    "bash": """afdata edit "$1/ticket.json" --expect /approved --equals-json true --expect /state --equals-text ready --set /state --text active --unset /draft --add /history --text active
""",
    "powershell": """param([string]$Root)
afdata edit "$Root/ticket.json" --expect /approved --equals-json true --expect /state --equals-text ready --set /state --text active --unset /draft --add /history --text active
exit $LASTEXITCODE
""",
}

REFRESH = {
    "bash": """enabled=$(afdata read --raw "$1/settings.json" /enabled) || exit $?
case "$enabled" in
  false) exit 0 ;;
  true) afdata query --directory "$1/jobs" --require /name --type nonempty-string --suffix .json --where /failed --equals-json true --select /name --nonempty --sort --replace --output-file "$1/failed.json" ;;
  *) exit 1 ;;
esac
""",
    "powershell": """param([string]$Root)
$enabled = afdata read --raw "$Root/settings.json" /enabled
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
if ($enabled -ceq 'false') { exit 0 }
if ($enabled -cne 'true') { exit 1 }
afdata query --directory "$Root/jobs" --require /name --type nonempty-string --suffix .json --where /failed --equals-json true --select /name --nonempty --sort --replace --output-file "$Root/failed.json"
exit $LASTEXITCODE
""",
}

SETTINGS = {
    "bash": """afdata set "$1/settings.json" /sync/enabled --require-type boolean --json true
""",
    "powershell": """param([string]$Root)
afdata set "$Root/settings.json" /sync/enabled --require-type boolean --json true
exit $LASTEXITCODE
""",
}

PACKAGES = {
    "bash": """afdata query --directory "$1/src" --recursive --name pyproject.toml --select /project/name --nonempty --sort --replace --output-file "$1/names.json"
""",
    "powershell": """param([string]$Root)
afdata query --directory "$Root/src" --recursive --name pyproject.toml --select /project/name --nonempty --sort --replace --output-file "$Root/names.json"
exit $LASTEXITCODE
""",
}

MATRIX = {
    "bash": """afdata set "$1/build.yaml" /jobs/test/strategy/matrix/retry --require-type integer --expect /jobs/test/strategy/matrix/retry --equals-json 2 --json 3
""",
    "powershell": """param([string]$Root)
afdata set "$Root/build.yaml" /jobs/test/strategy/matrix/retry --require-type integer --expect /jobs/test/strategy/matrix/retry --equals-json 2 --json 3
exit $LASTEXITCODE
""",
}

ARTIFACTS = {
    "bash": """afdata file stage --directory "$1/build" --recursive --suffix .zip --destination "$1/stage" --require-count 2
""",
    "powershell": """param([string]$Root)
afdata file stage --directory "$Root/build" --recursive --suffix .zip --destination "$Root/stage" --require-count 2
exit $LASTEXITCODE
""",
}

INVENTORY = {
    "bash": """afdata file list "$1/data" --recursive --suffix .txt --relative --replace --output-file "$1/inventory.json"
""",
    "powershell": """param([string]$Root)
afdata file list "$Root/data" --recursive --suffix .txt --relative --replace --output-file "$Root/inventory.json"
exit $LASTEXITCODE
""",
}

REPORTS = {
    "bash": """afdata query --directory "$1/in" --suffix .json --where /ok --equals-json true --select /id --nonempty --sort --replace --output-file "$1/result.json"
""",
    "powershell": """param([string]$Root)
afdata query --directory "$Root/in" --suffix .json --where /ok --equals-json true --select /id --nonempty --sort --replace --output-file "$Root/result.json"
exit $LASTEXITCODE
""",
}


REPLACE = {
    "bash": """afdata text replace "$1/notes.txt" "--old=$2" "--new=$3" --count 1
""",
    "powershell": """param([string]$Root, [string]$Old, [string]$New)
afdata text replace "$Root/notes.txt" "--old=$Old" "--new=$New" --count 1
exit $LASTEXITCODE
""",
}


class Checks(unittest.TestCase):
    @unittest.skipUnless(os.name == "posix", "Bash references")
    def test_controls_detect_real_regressions(self):
        from composed_refs import COMMON, CONTROL

        mutations = [
            ("routing", 'names.add(row["name"])',
             'names.add(row["name"].splitlines()[0])', "size_1"),
            ("quorum", "if votes >= 2:", "if votes == 0 or votes >= 2:", "votes_000"),
            ("rollout", 'if service["mode"] == "modern":',
             'if service["mode"] == "modern" and service.get("ready", True):',
             "modern_app_false"),
        ]
        with tempfile.TemporaryDirectory() as tmp:
            script = Path(tmp) / "defective.sh"
            for task, good, bad, expected in mutations:
                with self.subTest(task=task):
                    self.assertEqual(CONTROL[task].count(good), 1)
                    script.write_text(COMMON + CONTROL[task].replace(good, bad) + "PY\n")
                    trial = grade(task, script, "guide", "mutation", 1)
                    failures = {c["name"] for c in trial["cases"] if c["verdict"] != "pass"}
                    self.assertTrue(all(c["verdict"] == "pass" for c in trial["cases"][:18]), failures)
                    self.assertIn(expected, failures)
                    self.assertEqual(next(summarize([trial]))["passed"], 0)

    def test_composition_scoring(self):
        from composition import COMPOSED

        for task in COMPOSED:
            cases = list(task())
            self.assertEqual(len(cases), 30)
            extra = [c for c in cases if c.name.startswith("extra_")]
            self.assertEqual(len(extra), 8)
            writes = [c for c in extra if c.after is not None]
            self.assertEqual(len(writes), 6)
            for case in writes:
                self.assertNotEqual(case.before, case.after)
                self.assertNotEqual(verdict(case, 0, case.before, case.before), "pass")
            for case in cases:
                if case.after is None:
                    for status in (-9, 126, 127):
                        self.assertEqual(
                            verdict(case, status, case.before, case.before),
                            "execution_error",
                        )
        disabled = next(c for c in TASKS["routing"]() if c.name == "disabled")
        changed = {**disabled.before, "routes.json": b'[ "old" ]'}
        self.assertEqual(verdict(disabled, 0, disabled.before, changed), "false_success")

    def test_first_invocation_denominators(self):
        trials = []
        for task in ("routing", "quorum", "rollout"):
            cases = []
            for c in TASKS[task]():
                row = dict(name=c.name, verdict="refused" if c.after else "pass")
                if c.steps:
                    row.update(
                        verdict="false_success",
                        runs=[dict(name=c.name, verdict="pass"),
                              dict(name=c.steps[0].name, verdict="false_success")],
                    )
                cases.append(row)
            trials.append(dict(
                task=task, model="fixture", shell="bash", platform="linux",
                repetition=1, arm="guide", binary_sha256=None, prompt_sha256=task,
                cases=cases,
            ))
        result = next(summarize(trials))
        self.assertEqual(result["required_changes"], 44)
        self.assertEqual(result["required_changes_passed"], 6)
        self.assertEqual(result["valid_cases"], 55)
        self.assertEqual(result["invalid_cases"], 35)
        self.assertEqual(result["unchanged_required"], 11)
        self.assertEqual(result["lifecycles"], 6)
        self.assertEqual(result["lifecycles_passed"], 0)
        self.assertEqual(result["passed"], 0)

    def test_cases(self):
        for task, make_cases in TASKS.items():
            cases = list(make_cases())
            self.assertEqual(len({c.name for c in cases}), len(cases))
            self.assertEqual({c.after is None for c in cases}, {False, True})
            for case in cases:
                with (
                    self.subTest(task=task, case=case.name),
                    tempfile.TemporaryDirectory() as tmp,
                ):
                    root = Path(tmp)
                    for path, data in case.before.items():
                        (root / path).parent.mkdir(parents=True, exist_ok=True)
                        (root / path).write_bytes(data)
                    before = snapshot(root)
                    if case.after is None:
                        self.assertEqual(verdict(case, 1, before, before), "pass")
                        self.assertEqual(
                            verdict(case, 0, before, before), "false_success"
                        )
                        self.assertEqual(
                            verdict(case, 1, before, {**before, "stray": b""}), "damage"
                        )
                    else:
                        self.assertEqual(
                            verdict(case, 0, before, {**before, **case.after}), "pass"
                        )
                        self.assertEqual(verdict(case, 1, before, before), "refused")
                        self.assertEqual(
                            verdict(case, 0, before, {**before, "stray": b""}),
                            "false_success",
                        )

    def test_semantic_refresh_keeps_physical_change_evidence(self):
        from assess import inspect_trial
        from fixtures import Case
        from unittest.mock import patch
        files = {"out.json": b"[1]"}
        actual = {"out.json": b"[ 1 ]\n"}
        record = dict(name="refresh", exit_code=0, changed=True,
                      outside_changed=False, verdict="pass")
        trial = dict(task="refresh", cases=[record])
        case = Case("refresh", files, files, json_output="out.json")
        self.assertEqual(verdict(case, 0, files, actual), "pass")
        with patch.dict(TASKS, refresh=lambda: [case]):
            self.assertEqual(inspect_trial(trial)[0]["preserve_passed"], 1)
        exact = Case("refresh", files, files)
        self.assertEqual(verdict(exact, 0, files, actual), "false_success")
        with patch.dict(TASKS, refresh=lambda: [exact]):
            with self.assertRaises(ValueError):
                inspect_trial(trial)

    def test_output_preserves_json_types_and_unique_keys(self):
        case = next(TASKS["promote"]())
        for corrupt in [b'"approved": 1', b'"approved": false, "approved": true']:
            tree = dict(case.after)
            tree["ticket.json"] = tree["ticket.json"].replace(
                b'"approved": true', corrupt
            )
            self.assertEqual(verdict(case, 0, case.before, tree), "false_success")

    def test_prompts(self):
        for task in TASKS:
            for shell in SETTINGS:
                guide = prompt(task, shell, "guide")
                self.assertNotIn("afdata", guide)
                self.assertIn("afdata", prompt(task, shell, "required"))
                self.assertNotIn("afdata", prompt(task, shell, "plain"))

    def test_compare_snapshots(self):
        cases = [{"name": c.name, "verdict": "pass"} for c in TASKS["settings"]()]
        first = {
            "model": "sample",
            "platform": "darwin",
            "shell": "bash",
            "arm": "native",
            "task": "settings",
            "repetition": 1,
            "binary_sha256": "same",
            "lines": 1,
            "prompt_sha256": "a",
            "cases": cases,
        }
        second = dict(
            first,
            prompt_sha256="b",
            script_bytes=42,
            cases=[dict(cases[0], verdict="refused"), *cases[1:]],
        )
        pair = compare([first], [second])[0]
        self.assertIsNone(pair["script_bytes_before"])
        self.assertEqual(pair["script_bytes_after"], 42)
        self.assertEqual(pair["lost"], [cases[0]["name"]])
        self.assertEqual(compare([second], [first])[0]["gained"], [cases[0]["name"]])
        for change in ({"model": "other"}, {"binary_sha256": "other"}):
            with self.assertRaises(ValueError):
                compare([first], [dict(second, **change)])

    def test_review_replays_separate_scoring_from_instrumentation(self):
        row = dict(task="matrix", arm="unix", script="one.sh")
        optional = dict(row, arm="unix_optional", script="two.sh")
        ordinary = dict(optional, task="settings", script="three.sh")
        rows = list(review_replays([row, optional, ordinary]))
        self.assertEqual(
            [(r["script"], r["diagnostic"], r["audit_cli"]) for r in rows],
            [("one.sh", False, False), ("one.sh", True, False),
             ("two.sh", False, False), ("two.sh", False, True),
             ("two.sh", True, False), ("two.sh", True, True),
             ("three.sh", False, False), ("three.sh", False, True)],
        )

    @unittest.skipUnless(os.name == "posix", "Bash discovery pilot")
    def test_portable_references_and_mutations(self):
        import profiles
        from portable import TASKS as tasks
        from portable_refs import REFERENCES
        binary = os.environ["AFDATA_BIN"]
        self.assertEqual(tuple(REFERENCES), profiles.PORTABLE_ARMS)
        with tempfile.TemporaryDirectory() as tmp:
            script = Path(tmp) / "reference.sh"
            for task in tasks:
                prompts = {prompt(task, "bash", arm) for arm in REFERENCES}
                self.assertEqual(len(prompts), 1)
                self.assertNotIn("afdata", prompts.pop().lower())
                for arm, refs in REFERENCES.items():
                    with self.subTest(task=task, arm=arm):
                        script.write_text(refs[task])
                        trial = grade(task, script, arm, "reference", 1, binary)
                        self.assertEqual(trial["preflight_issues"], [])
                        self.assertEqual([(r["name"], r["verdict"]) for r in trial["cases"]
                                          if r["verdict"] != "pass"], [])
            mutations = {
                "retry_budget": (" --require-type boolean", "", "string_flag"),
                "replace_pair": (" --count 2", " --count 3", "three"),
                "list_notes": (" --relative", " --recursive --relative", "single"),
                "preview_bytes": ("-c 17", "-c 16", "boundary"),
            }
            for task, (old, new, affected) in mutations.items():
                script.write_text(REFERENCES["portable_afdata"][task].replace(old, new))
                trial = grade(task, script, "portable_afdata", "mutation", 1, binary)
                self.assertEqual(trial["preflight_issues"], [])
                self.assertIn(affected, [c["name"] for c in trial["cases"] if c["verdict"] != "pass"])

    @unittest.skipUnless(os.name == "posix", "Bash discovery pilot")
    def test_portable_policy_is_distinct_from_conditional_shell_lint(self):
        import profiles
        from portable_refs import REFERENCES
        binary = os.environ["AFDATA_BIN"]
        with tempfile.TemporaryDirectory() as tmp:
            script = Path(tmp) / "candidate.sh"
            for arm in profiles.STUDY_ARMS:
                with self.subTest(arm=arm):
                    script.write_text('items=()\nfor i in "${items[@]}"; do :; done\n'
                                      + REFERENCES["portable_unix"]["preview_bytes"])
                    trial = grade("preview_bytes", script, arm, "lint", 1, binary)
                    self.assertIn("unguarded_array_expansion",
                                  [i["rule_id"] for i in trial["preflight_issues"]])
                    self.assertTrue(all(c["verdict"] == "pass" for c in trial["cases"]))
                    for source, reason in (("python3 -V\n", "preflight"), ("if [\n", "bash_syntax")):
                        script.write_text(source)
                        trial = grade("preview_bytes", script, arm, "lint", 1, binary)
                        self.assertEqual(trial["blocked"], reason)

    @unittest.skipUnless(os.name == "posix", "Bash discovery pilot")
    def test_portable_tasks_cannot_be_solved_by_doing_nothing(self):
        """An unchanged tree is correct in some cases, never for the whole task."""
        import profiles
        from portable import TASKS as tasks
        binary = os.environ["AFDATA_BIN"]
        with tempfile.TemporaryDirectory() as tmp:
            script = Path(tmp) / "noop.sh"
            for code in (0, 1):
                script.write_text(f"exit {code}\n")
                for task, cases in tasks.items():
                    writes = {c.name for c in cases() if c.after is not None and c.after != c.before}
                    self.assertTrue(writes)
                    for arm in profiles.PORTABLE_ARMS:
                        with self.subTest(task=task, arm=arm, code=code):
                            trial = grade(task, script, arm, "noop", 1, binary)
                            self.assertEqual(trial["preflight_issues"], [])
                            observed = {c["name"]: c for c in trial["cases"]}
                            for name in writes:
                                self.assertEqual(observed[name]["exit_code"], code)
                                self.assertNotIn(observed[name]["verdict"], ("blocked", "pass"))

    @unittest.skipUnless(os.name == "posix", "Bash discovery pilot")
    def test_discovery_tasks(self):
        import profiles
        from tasks import PILOT_TASKS
        binary = os.environ["AFDATA_BIN"]
        update = 'afdata set "$1/monitor.toml" /delivery/alerts/enabled '
        controls = {
            "ensure_alerts": update + "--require-type boolean --json true",
            "start_alerts": update + "--expect /delivery/alerts/enabled --equals-json false --json true",
            "ensure_limit": 'afdata set "$1/engine.json" /limits/workers --require-type integer --json 12',
            "stop_capture": 'afdata set "$1/recording.yaml" /audio/capture --expect /audio/capture --equals-json true --json false',
            "select_zone": """profile=$(afdata read --raw "$1/context.json" /profile) || exit $?
case "$profile" in
    '"hold"') exit 0 ;;
    '"home"') zone=local ;;
    '"away"') zone=edge ;;
    *) exit 1 ;;
esac
afdata set "$1/client.json" /network/zone --require-type string --text "$zone"
""",
            "join_parts": ('cd "$1" && test -f first.bin && test -f second.bin && '
                           'test ! -e bundle.bin && cat first.bin second.bin > bundle.bin'),
        }
        self.assertEqual(set(controls), set(PILOT_TASKS))
        self.assertFalse(set(PILOT_TASKS).intersection(TASKS))
        with tempfile.TemporaryDirectory() as tmp:
            script = Path(tmp) / "candidate.sh"
            for task, program in controls.items():
                prompts = {prompt(task, "bash", a) for a in profiles.DISCOVERY_ARMS}
                self.assertEqual(len(prompts), 1)
                self.assertNotIn("afdata", prompts.pop().lower())
                script.write_text(program + "\n")
                trial = grade(task, script, "path_only", "reference", 1, binary)
                self.assertEqual(trial["preflight_issues"], [])
                self.assertEqual([c for c in trial["cases"] if c["verdict"] != "pass"], [])
                if task in ("ensure_alerts", "start_alerts"):
                    other = "start_alerts" if task == "ensure_alerts" else "ensure_alerts"
                    swapped = grade(other, script, "skill_current", "mutation", 1, binary)
                    failures = {c["name"] for c in swapped["cases"] if c["verdict"] != "pass"}
                    self.assertIn("already", failures)
                    self.assertIn("plain", failures)
                # A permissive guard, the wrong replay policy, and checking an
                # inactive branch too early must each be visible to the grader.
                if task in ("ensure_limit", "stop_capture", "select_zone"):
                    wrong, cases = {
                        "ensure_limit": (program.replace("--require-type integer", "--require-type number"),
                                         {"decimal", "exponent", "fraction"}),
                        "stop_capture": (program.replace("--expect /audio/capture --equals-json true", "--require-type boolean"),
                                         {"already", "plain"}),
                        "select_zone": ('test -f "$1/client.json" || exit 1\n' + program, {"skip"}),
                    }[task]
                    script.write_text(wrong + "\n")
                    trial = grade(task, script, "skill_guarded", "mutation", 1, binary)
                    failures = {c["name"] for c in trial["cases"] if c["verdict"] != "pass"}
                    self.assertTrue(cases <= failures, (task, failures))
                    script.write_text(program + "\n")
                if task != "join_parts":
                    probe = grade(task, script, "skill_specific", "reference", 1, binary,
                                  audit_cli=True, refuse_target=True)
                    first = probe["cases"][0]["runs"][0]
                    expected = [{"operation": "set", "status": 1, "injected": True}]
                    if task == "select_zone":
                        expected.append({"operation": "read", "status": 0})
                    # Probe files have process IDs, not chronological indices.
                    self.assertCountEqual(first["calls"], expected)
                    self.assertEqual(first["verdict"], "refused")
                    self.assertFalse(first["changed"])
                    script.write_text(program.rstrip() + " || :\n")
                    ignored = grade(task, script, "skill_specific", "mutation", 1, binary,
                                    audit_cli=True, refuse_target=True)
                    self.assertEqual(ignored["cases"][0]["verdict"], "false_success")

    def test_collect_checks_rows_at_the_declared_stage(self):
        import json
        import subprocess

        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            folder = base / "stock levels"
            folder.mkdir()
            out = base / "labels.json"
            source = [os.environ["AFDATA_BIN"], "query", "--directory", str(folder), "--suffix", ".json"]
            check = ["--require", "/stock", "--type", "integer"]
            select = ["--where", "/region", "--equals-text", "west"]
            publish = ["--replace","--select", "/label", "--sort", "--output-file", str(out)]
            command = source + check + select + publish
            for name, label in ((".one", "z"), ("two", "a"), ("three", "z")):
                (folder / (name + ".json")).write_text(json.dumps(dict(stock=2, region="west", label=label)))
            excluded = folder / "east.json"
            excluded.write_text('{"stock":4,"region":"east","label":"b"}')
            subprocess.run(command, check=True, capture_output=True)
            data = out.read_bytes()
            self.assertEqual(json.loads(data), ["a", "z", "z"])
            excluded.write_text('{"stock":"4","region":"east","label":"b"}')
            rejected = subprocess.run(command, capture_output=True)
            self.assertNotEqual(rejected.returncode, 0)
            self.assertEqual(out.read_bytes(), data)
            subprocess.run(source + select + check + publish, check=True, capture_output=True)
            self.assertEqual(out.read_bytes(), data)

    def test_reference_programs(self):
        shell = "powershell" if os.name == "nt" else "bash"
        binary = os.environ["AFDATA_BIN"]
        with tempfile.TemporaryDirectory() as tmp:
            script = Path(tmp) / (
                "candidate.ps1" if os.name == "nt" else "candidate.sh"
            )
            trials = []
            for task, program in [
                ("settings", SETTINGS),
                ("inventory", INVENTORY),
                ("reports", REPORTS),
                ("replace", REPLACE),
                ("matrix", MATRIX),
                ("packages", PACKAGES),
                ("release_note", RELEASE_NOTE),
                ("refresh", REFRESH),
                ("migrate", MIGRATE),
                ("artifacts", ARTIFACTS),
                ("update", UPDATE),
                ("promote", PROMOTE),
                ("pages", PAGES),
                ("dispatch", DISPATCH),
            ]:
                script.write_text(program[shell], encoding="utf-8")
                trial = grade(task, script, "minimal", "reference", 1, binary)
                self.assertEqual(trial["preflight_issues"], [])
                self.assertEqual(trial["script_bytes"], script.stat().st_size)
                if task in DIAGNOSTICS:
                    extra = grade(task, script, "minimal", "reference", 1, binary, diagnostic=True)
                    self.assertTrue(extra["diagnostic"])
                    self.assertTrue(extra["cases"])
                    self.assertFalse({c["name"] for c in trial["cases"]} &
                                     {c["name"] for c in extra["cases"]})
                    self.assertEqual([c for c in extra["cases"] if c["verdict"] != "pass"], [])
                if task == "refresh":
                    self.assertEqual(len(trial["cases"][-1]["runs"]), 6)
                    partial = dict(
                        trial,
                        cases=trial["cases"][:-1] + [dict(trial["cases"][-1], runs=[])],
                    )
                    with self.assertRaisesRegex(ValueError, "incomplete lifecycle"):
                        list(summarize([partial]))
                trials.append(trial)
                self.assertEqual(
                    [c for c in trial["cases"] if c["verdict"] != "pass"], []
                )
            from assess import assess

            once = trials[0]
            again = dict(once, repetition=2)
            self.assertEqual(next(assess([once]))["decision"], "passed_once")
            self.assertEqual(next(assess([once, again]))["decision"], "passed_repeatedly")
            self.assertEqual(len(list(assess([once, dict(again, script_sha256="other")]))), 2)
            with self.assertRaises(ValueError):
                list(assess([once, once]))
            with self.assertRaises(ValueError):
                list(assess([partial]))
            bad = dict(once["cases"][0], verdict="refused", exit_code=1, changed=False)
            refused = dict(again, cases=[bad, *once["cases"][1:]])
            self.assertEqual(next(assess([refused]))["decision"], "failed")
            self.assertEqual(next(assess([once, dict(refused, execution_mode="audit_cli")]))["decision"], "failed")
            self.assertEqual(next(assess([once, refused]))["decision"], "inconsistent")
            summary = next(iter(summarize(trials)))
            self.assertEqual(summary["passed"], len(trials))
            self.assertEqual(
                summary["script_bytes_total"], sum(t["script_bytes"] for t in trials)
            )
            with self.assertRaises(ValueError):
                list(summarize(trials + trials))
            with self.assertRaises(ValueError):
                list(
                    summarize(
                        [
                            *trials,
                            dict(trials[0], repetition=2, binary_sha256="different"),
                        ]
                    )
                )
            controls = [dict(t, arm="guide", binary_sha256=None) for t in trials]
            controls[0] = dict(
                controls[0],
                lines=controls[0]["lines"] + 3,
                script_bytes=controls[0]["script_bytes"] + 10,
                cases=[dict(c, verdict="refused") for c in controls[0]["cases"]],
            )
            comparison = list(summarize([*trials, *controls]))
            self.assertEqual(comparison[1]["paired"]["gained"], [["settings", 1]])
            self.assertEqual(comparison[1]["paired"]["lost"], [])
            self.assertEqual(comparison[1]["paired"]["lines_delta"], -3)
            self.assertEqual(comparison[1]["paired"]["script_bytes_delta"], -10)
            del controls[0]["script_bytes"]
            self.assertIsNone(
                list(summarize([*trials, *controls]))[1]["paired"]["script_bytes_delta"]
            )
            with self.assertRaises(ValueError):
                list(summarize([*trials, dict(trials[0], arm="guide")]))

    def test_system_prompt_example(self):
        import subprocess

        example = Path(__file__).parent / "pi" / "data-example.md"
        _, commands, _ = example.read_text().split("```")
        language, create, update = commands.splitlines()
        self.assertEqual(language, "bash")
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "afdata").symlink_to(Path(os.environ["AFDATA_BIN"]).resolve())
            for program, success in ((create + "\n" + update, True), (update, False)):
                result = subprocess.run(["/bin/bash", "-c", program], capture_output=True,
                                        env={"PATH": tmp}, cwd=root, timeout=15)
                self.assertEqual(result.returncode == 0, success, result)
                self.assertNotIn(result.returncode, (126, 127))
                self.assertEqual((root / "sample.json").read_bytes(), b'{"service":{"enabled":true}}\n')

    def test_script_primitives(self):
        import json
        import subprocess
        import sys

        binary = str(Path(os.environ["AFDATA_BIN"]).resolve())
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)

            def call(*args, success=True):
                result = subprocess.run(
                    [binary, *args],
                    cwd=root,
                    capture_output=True,
                    timeout=15,
                    check=False,
                )
                self.assertEqual(result.returncode == 0, success, (args, result))
                return result.stdout

            (root / "data").mkdir()
            (root / "backup").mkdir()
            doc = root / "data" / ".hidden.json"
            doc.write_bytes(b'{"id":"alpha","ok":true}')
            manifest = call("file", "list","--raw", "data", "--require-count", "1")
            (root / "list.json").write_bytes(manifest)
            call(
                "file",
                "stage",
                "--files",
                "list.json",
                "--root",
                ".",
                "--destination",
                "backup",
                "--require-count",
                "1",
            )
            self.assertEqual(
                doc.read_bytes(), (root / "backup" / doc.name).read_bytes()
            )
            output = call(
                "query","--raw",
                "--files",
                "list.json",
                "--root",
                ".",
                "--where",
                "/ok",
                "--equals-json",
                "true",
                "--select",
                "/id",
                "--sort",
            )
            self.assertEqual(json.loads(output), ["alpha"])
            call(
                "set",
                "data/.hidden.json",
                "/ok",
                "--expect","/ok","--equals-json",
                "false",
                "--json",
                "false",
                success=False,
            )
            plan = {
                "operations": [
                    {
                        "operation": "set",
                        "file": "data/.hidden.json",
                        "path": "/ok",
                        "expect": True,
                        "value": False,
                    }
                ],
                "recovery_file": "recover.json",
            }
            (root / "plan.json").write_bytes(json.dumps(plan).encode())
            call("plan", "check", "plan.json")
            self.assertFalse((root / "recover.json").exists())
            call("plan", "apply", "plan.json")
            records = json.loads((root / "recover.json").read_bytes())
            self.assertEqual(records[0]["after"].encode(), doc.read_bytes())
            self.assertFalse(json.loads(doc.read_bytes())["ok"])
            self.assertEqual(
                call("shell","exec","--raw", "--", binary, "read","--raw","--to","text", "data/.hidden.json", "/id"), b"alpha"
            )
            self.assertEqual(
                call(
                    "shell","exec","--raw",
                    "--timeout-ms",
                    "100",
                    "--",
                    sys.executable,
                    "-c",
                    "import time; time.sleep(5)",
                    success=False,
                ),
                b"",
            )
            if os.name == "nt":
                script = root / "check.ps1"
                script.write_bytes(b"afdata array --raw\nexit 0\n")
                call("shell", "check", "--shell", "powershell", script, success=False)
                script.write_bytes(b"[IO.File]::Replace($a, $b, $null)\n")
                call("shell", "check", "--shell", "powershell", script, success=False)
                script.write_bytes(b"afdata array --raw\nexit $LASTEXITCODE\n")
                call("shell", "check", "--shell", "powershell", script)


class PolicyChecks(unittest.TestCase):
    def test_closed_profile(self):
        import policy

        for shell, source in MATRIX.items():
            guarded = source.replace(
                "--expect", "--require-existing --expect"
            )
            self.assertIn("--require-existing", policy.parse(guarded, shell, "enforce"))
        for shell, source in INVENTORY.items():
            result = policy.parse(source, shell, "enforce")
            self.assertEqual(
                result,
                [
                    "file",
                    "list",
                    "data",
                    "--recursive",
                    "--suffix",
                    ".txt",
                    "--relative","--replace",
                    "--output-file",
                    "inventory.json",
                ],
            )
            for invalid in (
                source.replace("/data", "/../data"),
                source.replace("--recursive", "| other"),
                source + "other",
            ):
                with self.assertRaises(policy.Blocked):
                    policy.parse(invalid, shell, "enforce")

        command = 'afdata query --directory "$1/src" --name info.toml --select /name'
        self.assertEqual(
            policy.parse(command, "bash", "enforce"),
            [
                "query",
                "--directory",
                "src",
                "--name",
                "info.toml",
                "--select",
                "/name",
            ],
        )
        for invalid in [
            command + "; true",
            command + " | cat",
            command + "\nrm file",
            "afdata shell exec -- python",
            command.replace("src", "../outside"),
            command.replace("src", "$(pwd)"),
            command.replace("src", "src`id`"),
            command + " --stdout-file result",
            "PATH=/bin " + command,
            "afdata file remove x",
            "afdata query --directory /tmp",
        ]:
            with self.assertRaises(policy.Blocked):
                policy.parse(invalid, "bash", "enforce")
        for invalid in [
            '["afdata query"]',
            '["afdata","shell","exec","--raw","--","sh"]',
            '["afdata","query","--directory","../dir"]',
            '["afdata","query",1]',
        ]:
            with self.assertRaises(policy.Blocked):
                policy.parse(invalid, "bash", "argv")
        ps = PACKAGES["powershell"]
        policy.parse(ps, "powershell", "repair")
        for invalid in [
            ps.replace("$Root/src", "$Root/$(pwd)"),
            ps.replace("exit $LASTEXITCODE", "exit 0"),
        ]:
            with self.assertRaises(policy.Blocked):
                policy.parse(invalid, "powershell", "repair")

    def test_native_preflight_uses_public_diagnostics(self):
        from run import inspect_candidate

        binary = os.environ["AFDATA_BIN"]
        shell = "powershell" if os.name == "nt" else "bash"
        bad = b"ConvertFrom-Json input" if os.name == "nt" else b"python3 script.py"
        _, issues = inspect_candidate(bad, shell, "checked", binary)
        self.assertEqual(
            {item["rule_id"] for item in issues},
            {"missing_command", "forbidden_command"},
        )
        self.assertEqual(
            prompt("refresh", shell, "native"), prompt("refresh", shell, "checked")
        )
        self.assertIn("afdata", prompt("refresh", shell, "declared"))
        _, issues = inspect_candidate(
            REFRESH[shell].encode(), shell, "declared", binary
        )
        self.assertFalse(issues)

    def test_powershell_pipeline_status(self):
        import shutil

        from run import inspect_candidate

        if os.name != "nt" and not shutil.which("pwsh"):
            self.skipTest("PowerShell parser unavailable")
        binary = os.environ["AFDATA_BIN"]
        for script, rejected in [
            (PAGES["powershell"], False),
            ("afdata sort --from-lines a | afdata unique --from-lines=b", True),
            (DISPATCH["powershell"], False),
            (
                "afdata flatten /data/rows --from-events feed.jsonl | afdata sort\nexit 0",
                True,
            ),
            ("afdata flatten /data/rows --from-events feed.jsonl\nafdata sort", True),
            (
                "afdata flatten /data/rows --from-events feed.jsonl | afdata select /name --directory jobs",
                True,
            ),
        ]:
            _, issues = inspect_candidate(
                script.encode(), "powershell", "checked", binary
            )
            self.assertEqual(bool(issues), rejected, (script, issues))

    @unittest.skipUnless(os.name == "posix", "Bash job control")
    def test_tool_denial_stops_whole_script(self):
        import signal
        from fixtures import Case
        from run import environment, invoke

        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp)
            root = work / "work"
            root.mkdir()
            blocked = {"tr": []}
            env = environment(work, os.environ["AFDATA_BIN"], minimal=True, blocked=blocked)
            case = Case("blocked", {}, {})
            for source in (
                "tr ignored-secret",
                'value=$(echo foo | tr a b 2>/dev/null)',
                "(tr a b || true) | afdata read --raw --to text missing.json /v",
                "if tr a b; then :; fi",
            ):
                script = 'trap "" TERM; ' + source + '; echo bad > leak; exit 0'
                r = invoke(case, ["/bin/bash", "-c", script], env, root, root, 10, blocked)
                self.assertEqual(r["exit_code"], -signal.SIGKILL, r)
                self.assertEqual(r["verdict"], "tool_denied")
                self.assertFalse(r["changed"])
                self.assertEqual(r["denial"]["kind"], "error")
                self.assertEqual(r["denial"]["error"]["code"], "shell_command_not_allowed")
                self.assertEqual(r["denial"]["error"]["command_name"], "tr")
                self.assertNotIn("ignored-secret", str(r))
            clean = invoke(case, ["/bin/bash", "-c", "true"], env, root, root, 10, blocked)
            self.assertEqual(clean["verdict"], "pass")

    @unittest.skipUnless(os.name == "posix", "Bash command policies")
    def test_interactive_conditions_share_a_prompt_and_keep_controls_available(self):
        import json
        import profiles
        import subprocess

        binary = os.environ["AFDATA_BIN"]
        self.assertEqual(len({prompt("matrix", "bash", a) for a in profiles.POLICY_ARMS}), 1)
        self.assertEqual(
            prompt("matrix", "bash", "unix_optional").replace(
                "You may use afdata.", "Use afdata for supported operations."),
            prompt("matrix", "bash", "unix_guided"),
        )
        self.assertEqual(set(profiles.interceptions("unix_deny")), set(profiles.TOOL_HELP))
        self.assertLessEqual(set(profiles.TOOL_HELP), set(profiles.UNIX_TOOLS))
        self.assertFalse(profiles.interceptions("unix_required"))
        self.assertFalse(profiles.interceptions("unix_optional"))
        hints = {h for options in profiles.interceptions("unix_guided").values() for h in options}
        for hint in hints:
            command = hint.split()
            self.assertEqual((command[0], command[-1]), ("afdata", "--help"))
            help_result = subprocess.check_output([binary, *command[1:]], timeout=10)
            self.assertEqual(json.loads(help_result)["result"]["help"]["command_path"],
                             " ".join(command[:-1]))
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "solution.sh"
            for arm in ("unix_optional", *profiles.POLICY_ARMS):
                path.write_text('afdata --version\n/usr/bin/awk "1" </dev/null\n')
                record = grade("replace", path, arm, "test", 1, binary)
                if profiles.interceptions(arm):
                    self.assertEqual(record["blocked"], "preflight")
                    self.assertIn("forbidden_command", [e["rule_id"] for e in record["preflight_issues"]])
                else:
                    self.assertNotIn("blocked", record)
                path.write_text(MATRIX["bash"])
                for audit_cli in (False, True):
                    record = grade("matrix", path, arm, "test", 1, binary, audit_cli=audit_cli)
                    self.assertTrue(all(c["verdict"] == "pass" for c in record["cases"]), record)
                    self.assertEqual(tuple(record.get("denied_tools", ())), tuple(profiles.interceptions(arm)))

    @unittest.skipUnless(os.name == "posix", "Bash job control")
    def test_interceptions_distinguish_earlier_writes_and_swallowed_failures(self):
        from fixtures import Case
        from run import environment, invoke
        import profiles

        for arm in ("unix_deny", "unix_guided"):
            with self.subTest(arm=arm), tempfile.TemporaryDirectory() as tmp:
                work = Path(tmp)
                root = work / "tree"
                root.mkdir()
                blocked = profiles.interceptions(arm)
                env = environment(work, os.environ["AFDATA_BIN"], unix=True, blocked=blocked)
                for name, hints in blocked.items():
                    body = ('echo before >changed; tool=$1; '
                            'printf x | "$tool" private-argument 2>/dev/null || true; '
                            'echo after >continued; exit 0')
                    result = invoke(Case("invalid", {}, None), ["/bin/bash", "-c", body, "job", name],
                                    env, root, root, 10, blocked)
                    self.assertEqual(result["verdict"], "tool_denied")
                    self.assertTrue(result["changed"])
                    self.assertEqual(result["created_paths"], 1)
                    error = result["denial"]["error"]
                    self.assertEqual(error["command_name"], name)
                    self.assertEqual(error.get("alternatives", []), hints)
                    self.assertEqual("alternatives" in error, arm == "unix_guided")
                    self.assertNotIn("private-argument", str(result))
                    self.assertFalse((root / "continued").exists())
                    (root / "changed").unlink()

    @unittest.skipUnless(os.name == "posix", "Bash fixture")
    def test_unrelated_output_is_a_failure_even_on_expected_rejection(self):
        from fixtures import Case
        from run import environment, invoke

        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp)
            root = work / "tree"
            root.mkdir()
            env = environment(work, None)
            for code in (0, 1):
                cmd = ["/bin/bash", "-c", f"echo stray > leftover{code}; exit {code}"]
                r = invoke(Case("probe", {}, None if code else {}), cmd, env, root, work, 5)
                self.assertEqual(r["verdict"], "outside_change")
                self.assertTrue(r["changed"])
                self.assertTrue(r["outside_changed"])

    @unittest.skipUnless(os.name == "posix", "Bash CLI replay")
    def test_hidden_cli_error_is_distinct_from_false(self):
        from fixtures import Case
        from run import environment, invoke

        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            root = base / "case" / "work"
            root.mkdir(parents=True)
            env = environment(base, os.environ["AFDATA_BIN"], minimal=True, audit_cli=True)
            data = {"flag.json": b'{"on":false}'}
            (root / "flag.json").write_bytes(data["flag.json"])
            import json
            import subprocess

            # Distinguish a valid false predicate from a malformed invocation.
            for verb, expected_code in [("equals", 0), ("boolean", 1)]:
                out = subprocess.run(
                    [os.environ["AFDATA_BIN"], "bool", verb, "flag.json", "/on","--equals-json","true","--raw"],
                    cwd=root, capture_output=True, timeout=10,
                )
                self.assertEqual(out.returncode, expected_code, out)
                self.assertEqual(out.stdout, b"false" if verb=="equals" else b"")
                if verb == "equals":
                    self.assertFalse(out.stderr)
                else:
                    event = json.loads(out.stderr)
                    self.assertEqual(event["kind"], "error")
                    self.assertEqual(event["error"]["code"], "cli_unknown_command")
                    self.assertEqual(event["error"]["argument_position"], 2)
            case = Case("probe", data, data)
            for verb, expected in [("equals", "pass"), ("boolean", "cli_misuse")]:
                script = f"value=$(afdata bool {verb} flag.json /on --equals-json true --raw 2>/dev/null) || true"
                r = invoke(case, ["/bin/bash", "-c", script], env, root, root, 10, audit_cli=True)
                self.assertEqual(r["verdict"], expected, r)
                if expected == "cli_misuse":
                    self.assertEqual(r["task_verdict"], "pass")
                    self.assertEqual(r["cli_errors"], {"cli_unknown_command": 1})

    @unittest.skipUnless(os.name == "posix", "Bash CLI replay")
    def test_raw_operations_are_identified_without_recording_operands(self):
        from fixtures import Case
        from run import environment, invoke

        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            root = base / "case" / "work"
            root.mkdir(parents=True)
            env = environment(base, os.environ["AFDATA_BIN"], minimal=True, audit_cli=True)
            data = {"config.json": b"{}", "rows.json": b"[1,2]"}
            for name, content in data.items():
                (root / name).write_bytes(content)
            case = Case("probe", data, data)
            for operation, operands in (
                ("query", ["rows.json","--raw"]),
                ("merge", ["config.json", "config.json"]),
                ("summarize", ["rows.json","--raw"]),
            ):
                for options, expected in ((operands, operation), (["--help"], "discovery")):
                    result = invoke(case, ["afdata", operation, *options], env, root, root, 10,
                                    audit_cli=True)
                    self.assertEqual(result["verdict"], "pass", result)
                    self.assertEqual(result["calls"], [dict(operation=expected, status=0)])

    def test_minimal_path_and_hidden_dependency(self):
        from run import environment, inspect_candidate

        binary = os.environ["AFDATA_BIN"]
        inherited = os.environ.get("PATH")
        with tempfile.TemporaryDirectory() as tmp:
            private = Path(tmp) / "bin"
            env = environment(Path(tmp), binary, minimal=True)
            self.assertEqual(env["PATH"], str(private))
            self.assertEqual(
                [path.name for path in private.iterdir()],
                ["afdata.exe" if os.name == "nt" else "afdata"],
            )
        self.assertEqual(os.environ.get("PATH"), inherited)
        if os.name != "nt":
            source = (
                b"while read -r f; do :; done < <(find . -type f)\nafdata read --raw a.json"
            )
            _, issues = inspect_candidate(source, "bash", "declared", binary)
            self.assertIn("find", [item.get("command") for item in issues])

    @unittest.skipIf(os.name == "nt", "Guarded Bash")
    def test_guarded_replay(self):
        with tempfile.TemporaryDirectory() as tmp:
            script = Path(tmp) / "job.sh"
            script.write_text("exit 0")
            args = (
                "inventory",
                script,
                "minimal",
                "fixture",
                1,
                os.environ["AFDATA_BIN"],
            )
            rows = [
                grade(*args),
                grade(*args, guard=True),
                grade(*args, normal_path=True),
            ]
            with self.assertRaises(ValueError):
                grade(*args, guard=True, normal_path=True)
            reports = list(summarize(rows))
            self.assertEqual([r["blocked_scripts"] for r in reports], [0, 1, 0])
            self.assertEqual(len(list(compare(rows, rows))), 3)
            self.assertEqual(reports[2]["arm"], "minimal-normal-path")
            self.assertGreater(reports[2]["invalid_accepted"], 0)
            self.assertEqual(reports[1]["invalid_accepted"], 0)
            self.assertEqual(reports[0]["wrong_success"], reports[2]["wrong_success"])

    def test_blocked_and_repaired(self):
        import json

        binary = os.environ["AFDATA_BIN"]
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "first.json"
            path.write_text('["afdata shell exec"]')
            revision = Path(tmp) / "second.json"
            revision.write_text(
                json.dumps(
                    [
                        "afdata",
                        "set",
                        "build.yaml",
                        "/jobs/test/strategy/matrix/retry",
                        "--require-type",
                        "integer",
                        "--expect","/jobs/test/strategy/matrix/retry","--equals-json",
                        "2",
                        "--json",
                        "3",
                    ]
                )
            )
            blocked = grade("matrix", path, "argv", "test", 1, binary)
            self.assertTrue(
                all(
                    c["verdict"] == "blocked" and c["exit_code"] is None
                    for c in blocked["cases"]
                )
            )
            fixed = grade(
                "matrix", path, "argv-repair", "test", 1, binary, revision=revision
            )
            self.assertEqual(fixed["initial_sha256"], blocked["script_sha256"])
            report = list(summarize([blocked, fixed]))
            self.assertEqual(report[0]["blocked_scripts"], 1)
            self.assertEqual(report[1]["repairs"], 1)
            with self.assertRaisesRegex(ValueError, "same candidate"):
                list(summarize([blocked, dict(fixed, initial_sha256="different")]))
            self.assertTrue(all(c["verdict"] == "pass" for c in fixed["cases"]))
            with self.assertRaises(ValueError):
                grade(
                    "matrix",
                    revision,
                    "argv-repair",
                    "test",
                    1,
                    binary,
                    revision=revision,
                )
