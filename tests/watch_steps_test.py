"""Tests for watch.yml's alert job, which reports a failed watch run without the repository's scripts.

The job's one step is read from the workflow and run under bash with a stub gh first on PATH, so nothing
reaches the network. The stub answers gh api from a planted list of open issues, applying the step's own
--jq filter with the real jq, and records every other call.
"""
import json
import os
import shutil
import subprocess
import tempfile
import unittest

import yaml

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BASH = shutil.which("bash")
RUN_URL = "https://github.com/BHoM/nuget-publishing/actions/runs/1"

STUB_GH = """#!/usr/bin/env bash
if [ "$1" = api ] && [ -n "$STUB_API_FAILS" ]; then echo "HTTP 502" >&2; exit 1; fi
if [ "$1" = api ]; then
  shift
  filter=""
  while [ $# -gt 0 ]; do case "$1" in --jq) filter="$2"; shift 2 ;; *) echo "API $1" >> "$STUB_LOG"; shift ;; esac; done
  jq -r "$filter" "$STUB_ISSUES" | tr -d '\\r'
  exit
fi
printf '%s\\n' "$*" >> "$STUB_LOG"
"""


def workflow():
    with open(os.path.join(ROOT, ".github", "workflows", "watch.yml"), encoding="utf-8") as f:
        return yaml.safe_load(f)


def alert_job():
    return workflow()["jobs"]["alert"]


class AlertJobShapeTests(unittest.TestCase):
    def test_runs_after_watch_when_it_fails_or_is_cancelled(self):
        job = alert_job()
        self.assertEqual(job["needs"], ["watch"])
        self.assertEqual(job["if"], "always() && (contains(needs.*.result, 'failure') || contains(needs.*.result, 'cancelled'))")

    def test_holds_only_issues_write(self):
        self.assertEqual(alert_job()["permissions"], {"issues": "write"})

    def test_uses_no_action_and_no_repository_script(self):
        steps = alert_job()["steps"]
        self.assertEqual(len(steps), 1)
        self.assertNotIn("uses", steps[0])
        for word in ("scripts/", ".ps", "Watch", "pwsh", "checkout"):
            self.assertNotIn(word, steps[0]["run"])


@unittest.skipUnless(BASH and shutil.which("jq"), "needs bash and jq")
class AlertStepTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix="watch-alert-test-")
        self.stubs = os.path.join(self.tmp, "stubs")
        os.makedirs(self.stubs)
        path = os.path.join(self.stubs, "gh")
        with open(path, "w", encoding="utf-8", newline="\n") as f:
            f.write(STUB_GH)
        os.chmod(path, 0o755)
        self.log = os.path.join(self.tmp, "stub.log")
        self.issues = os.path.join(self.tmp, "issues.json")

    def tearDown(self):
        shutil.rmtree(self.tmp)

    def run_bash(self, issues, mention="@BHoM/nuget-publishers", api_fails=False):
        with open(self.issues, "w", encoding="utf-8") as f:
            json.dump(issues, f)
        open(self.log, "w").close()
        env = dict(os.environ)
        env.pop("STUB_API_FAILS", None)
        env.update({
            "PATH": self.stubs + os.pathsep + env.get("PATH", ""),
            "STUB_LOG": self.log.replace("\\", "/"),
            "STUB_ISSUES": self.issues.replace("\\", "/"),
            "GITHUB_REPOSITORY": "BHoM/nuget-publishing",
            "MENTION": mention,
            "RUN_URL": RUN_URL,
            "TRIGGER": "schedule",
        })
        if api_fails:
            env["STUB_API_FAILS"] = "1"
        proc = subprocess.run([BASH, "--noprofile", "--norc", "-c", alert_job()["steps"][0]["run"]], env=env,
                              capture_output=True, text=True)
        with open(self.log, encoding="utf-8") as f:
            return proc, f.read().splitlines()

    def run_step(self, issues, mention="@BHoM/nuget-publishers"):
        proc, lines = self.run_bash(issues, mention)
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
        self.assertEqual([line for line in lines if line.startswith("API ")],
                         ["API --paginate", "API repos/BHoM/nuget-publishing/issues?state=open&per_page=100"])
        return [line for line in lines if not line.startswith("API ")]

    def test_no_open_issue_opens_one_with_the_mention_and_run_link(self):
        calls = self.run_step([])
        self.assertEqual(calls, ["issue create --repo BHoM/nuget-publishing --title watch.yml failed --body "
                                 f"@BHoM/nuget-publishers The schedule run of watch.yml did not finish. {RUN_URL}"])

    def test_open_issue_with_the_title_gets_a_comment_instead(self):
        calls = self.run_step([{"number": 7, "title": "watch.yml failed"}, {"number": 9, "title": "watch.yml failed"}])
        self.assertEqual(len(calls), 1, calls)
        self.assertTrue(calls[0].startswith("issue comment 7 --repo BHoM/nuget-publishing --body @BHoM/nuget-publishers "), calls)

    def test_only_an_issue_with_exactly_that_title_counts(self):
        issues = [
            {"number": 3, "title": "watch.yml failed again"},
            {"number": 4, "title": "Watch.yml failed"},
            {"number": 5, "title": "watch.yml failed", "pull_request": {"url": "x"}},
        ]
        calls = self.run_step(issues)
        self.assertEqual(len(calls), 1, calls)
        self.assertTrue(calls[0].startswith("issue create "), calls)

    def test_a_failed_issue_lookup_fails_the_step_and_opens_nothing(self):
        proc, lines = self.run_bash([], api_fails=True)
        self.assertNotEqual(proc.returncode, 0, proc.stdout + proc.stderr)
        self.assertEqual(lines, [])

    def test_without_a_mention_the_body_starts_with_the_message(self):
        calls = self.run_step([], mention="")
        self.assertTrue(calls[0].endswith(f"--body The schedule run of watch.yml did not finish. {RUN_URL}"), calls)


if __name__ == "__main__":
    unittest.main()
