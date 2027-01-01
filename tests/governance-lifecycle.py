#!/usr/bin/env python3
"""Exercise the actual lifecycle commands against a deterministic GitHub API."""

import contextlib
import copy
import importlib.util
import io
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch


ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("lifecycle", ROOT / "scripts/governance-lifecycle.py")
lifecycle = importlib.util.module_from_spec(spec)
sys.modules[spec.name] = lifecycle
spec.loader.exec_module(lifecycle)
HEAD, BASE = "a" * 40, "b" * 40


class GitHub:
    def __init__(self):
        self.pr = {
            "number": 74, "state": "open", "draft": False,
            "title": "fix(geometry): preserve the reviewed title", "body": "Reviewed explanation",
            "base": {"ref": "main", "sha": BASE}, "head": {"sha": HEAD},
            "updated_at": "2027-01-01T17:55:03Z",
        }
        self.events = []
        self.siblings = []
        self.statuses = []
        self.merges = []
        self.failure = None
        self.rules = [
            {"type": kind} for kind in ("update", "deletion", "non_fast_forward")
        ] + [
            {"type": "pull_request", "parameters": {
                "allowed_merge_methods": ["merge"], "require_code_owner_review": True,
                "require_review_thread_resolution": True, "dismiss_stale_reviews_on_push": True,
                "require_last_push_approval": True, "required_approving_review_count": 1,
            }},
            {"type": "required_status_checks", "parameters": {
                "strict_required_status_checks_policy": True,
                "required_status_checks": [{"context": lifecycle.CONTEXT, "integration_id": 101}],
            }},
        ]

    def api(self, endpoint, *, paginate=False, token=None, method=None, fields=None):
        endpoint = endpoint.removeprefix("repos/Siderust/Fixture/")
        if self.failure == (endpoint, method):
            raise subprocess.CalledProcessError(1, ["gh", "api", endpoint])
        if endpoint == "pulls/74":
            return copy.deepcopy(self.pr)
        if endpoint.startswith("pulls?"):
            assert paginate
            return copy.deepcopy(([self.pr] if self.pr["state"] == "open" else []) + self.siblings)
        if endpoint.startswith("issues/74/timeline?"):
            assert paginate
            return copy.deepcopy(self.events)
        if endpoint == f"statuses/{HEAD}" and method == "POST":
            assert token == "status-key"
            entry = {**fields, "creator": {"id": 301, "type": "Bot"}}
            self.statuses.insert(0, entry)
            return entry
        if endpoint == f"commits/{HEAD}/statuses?per_page=100":
            assert paginate
            return copy.deepcopy(self.statuses)
        if endpoint == "rules/branches/main":
            return self.rules
        if endpoint == "pulls/74/merge" and method == "PUT":
            assert token == "merge-key"
            assert fields["sha"] == HEAD
            self.merges.append(fields)
            return {"merged": True}
        raise AssertionError(f"Unexpected API request: {endpoint} ({method})")


class GovernanceLifecycle(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.directory = Path(tmp.name)
        self.event_file = self.directory / "event.json"
        self.output_file = self.directory / "output"
        self.github = GitHub()
        self.env = {
            "GITHUB_REPOSITORY": "Siderust/Fixture", "GITHUB_SERVER_URL": "https://github.com",
            "GITHUB_EVENT_NAME": "pull_request_target", "GITHUB_EVENT_PATH": str(self.event_file),
            "GITHUB_OUTPUT": str(self.output_file), "GITHUB_RUN_ID": "151",
            "GITHUB_RUN_NUMBER": "15", "GITHUB_RUN_ATTEMPT": "1",
            "RUNNER_TEMP": tmp.name, "PR_NUMBER": "74", "EVENT_HEAD": HEAD,
            "APPROVED_BASE": BASE, "STATUS_APP_ID": "101", "STATUS_BOT_ID": "301",
            "STATUS_TOKEN": "status-key", "MERGE_TOKEN": "merge-key",
            "VALIDATION_OUTCOME": "passed",
        }
        self.event()

    def event(self):
        self.event_file.write_text(json.dumps({"pull_request": self.github.pr}))

    def command(self, action):
        self.output_file.write_text("")
        log = io.StringIO()
        with patch.dict(os.environ, self.env, clear=True), patch.object(lifecycle, "api", self.github.api):
            with contextlib.redirect_stdout(log), contextlib.redirect_stderr(log):
                result = lifecycle.main(action)
        outputs = dict(line.split("=", 1) for line in self.output_file.read_text().splitlines())
        return result, outputs, log.getvalue()

    def open(self):
        result, outputs, log = self.command("open")
        self.assertEqual(result, 0, log)
        self.env["EXPECTED_SNAPSHOT"] = outputs["snapshot"]
        self.assertEqual(self.github.statuses[0]["state"], "pending")
        return outputs["snapshot"]

    def capture(self):
        result, outputs, log = self.command("capture")
        self.assertEqual(result, 0, log)
        self.assertEqual(outputs["snapshot"], self.env["EXPECTED_SNAPSHOT"])

    def report(self, state, exit_code=0):
        self.assertEqual(self.command("report")[0], exit_code)
        self.assertEqual(self.github.statuses[0]["state"], state)

    def obsolete(self, action):
        saved = copy.deepcopy(self.github.statuses)
        result, outputs, log = self.command(action)
        self.assertEqual(result, 0, log)
        self.assertEqual(outputs.get("disposition"), "obsolete")
        self.assertEqual(self.github.statuses, saved)

    def close(self, merged=False):
        self.github.pr.update(state="closed", merged=merged)
        self.github.events.append({"event": "closed", "id": 10})

    def test_normal_validation_and_integration(self):
        self.open()
        self.capture()
        self.report("success")
        self.env["GITHUB_EVENT_NAME"] = "workflow_dispatch"
        self.capture()
        self.assertEqual(self.command("merge")[0], 0)
        self.assertEqual(self.github.merges, [{
            "merge_method": "merge", "sha": HEAD, "commit_title": self.github.pr["title"],
            "commit_message": "Merge pull request #74.",
        }])

    def test_policy_rejection_blocks_integration(self):
        self.open()
        self.capture()
        self.env["VALIDATION_OUTCOME"] = "rejected"
        self.report("failure", 1)
        self.assertEqual(self.command("merge")[0], 1)
        self.assertEqual(self.github.merges, [])

    def test_merge_before_validation_starts_preserves_success(self):
        self.open()
        self.report("success")
        self.env["GITHUB_RUN_NUMBER"] = "16"
        self.close(merged=True)
        self.obsolete("open")

    def test_merge_during_validation_does_not_replace_pending_with_failure(self):
        self.open()
        self.close(merged=True)
        self.obsolete("capture")
        self.env["VALIDATION_OUTCOME"] = "rejected"
        self.obsolete("report")

    def test_merge_between_validation_and_report(self):
        self.open()
        self.capture()
        self.close(merged=True)
        self.obsolete("report")

    def test_close_without_merge(self):
        self.open()
        self.capture()
        self.close()
        self.obsolete("report")

    def test_reopened_same_sha_needs_new_receipt(self):
        original = self.open()
        self.report("success")
        self.close()
        self.github.pr.update(state="open")
        self.github.events.append({"event": "reopened", "id": 11})
        self.assertEqual(self.command("merge")[0], 1)
        self.obsolete("report")
        self.event()
        self.env["GITHUB_RUN_NUMBER"] = "16"
        self.assertNotEqual(self.open(), original)
        self.report("success")

    def test_close_reopen_during_validation_invalidates_identical_snapshot(self):
        self.open()
        self.capture()
        self.close()
        self.github.pr.update(state="open")
        self.github.events.append({"event": "reopened", "id": 11})
        self.obsolete("report")

    def test_older_concurrent_and_rerun_attempts_cannot_reclaim_status(self):
        self.open()
        self.env["GITHUB_RUN_NUMBER"] = "16"
        self.open()
        self.report("success")
        self.env.update(GITHUB_RUN_NUMBER="15", GITHUB_RUN_ATTEMPT="2")
        self.obsolete("open")
        self.obsolete("report")
        self.env.update(GITHUB_RUN_NUMBER="16", GITHUB_RUN_ATTEMPT="2")
        self.open()
        self.report("success")
        self.env["GITHUB_RUN_ATTEMPT"] = "1"
        self.obsolete("report")

    def test_legacy_write_does_not_remove_newer_attempt_watermark(self):
        self.open()
        self.report("success")
        self.github.statuses.insert(0, {**self.github.statuses[0], "description": "Legacy status"})
        self.env["GITHUB_RUN_NUMBER"] = "14"
        self.obsolete("open")
        self.assertEqual(self.command("merge")[0], 1)

    def test_partial_rerun_cannot_complete_previous_attempt(self):
        self.open()
        self.env["GITHUB_RUN_ATTEMPT"] = "2"
        self.obsolete("report")
        self.assertEqual(self.command("merge")[0], 1)
        self.open()
        self.report("success")

    def test_edit_base_and_head_make_previous_success_ineligible(self):
        self.open()
        self.report("success")
        original = copy.deepcopy(self.github.pr)
        for key, value in (
            ("title", "fix: different"), ("body", "different"), ("draft", True),
            ("base", {"ref": "main", "sha": "c" * 40}),
            ("base", {"ref": "other", "sha": BASE}), ("head", {"sha": "c" * 40}),
        ):
            with self.subTest(key=key):
                self.github.pr = {**original, key: value}
                self.assertEqual(self.command("merge")[0], 1)
                self.obsolete("report")
        self.assertEqual(self.github.merges, [])

    def test_changed_event_cannot_open_status(self):
        self.github.pr["body"] = "Changed while queued"
        self.obsolete("open")
        self.assertEqual(self.github.statuses, [])

    def test_pending_blocks_merge_even_with_earlier_success(self):
        self.open()
        self.report("success")
        self.env["GITHUB_RUN_NUMBER"] = "16"
        self.open()
        self.assertEqual(self.command("merge")[0], 1)
        self.assertEqual(self.github.merges, [])

    def test_two_live_prs_with_shared_head_block_both_authority_paths(self):
        self.open()
        self.report("success")
        self.github.siblings.append({**self.github.pr, "number": 75})
        self.env["GITHUB_RUN_NUMBER"] = "16"
        self.obsolete("open")
        self.assertEqual(self.command("merge")[0], 1)
        self.assertEqual(self.github.merges, [])

    def test_wrong_app_or_legacy_success_cannot_authorize_integration(self):
        self.open()
        self.report("success")
        self.github.statuses[0]["creator"]["id"] = 302
        self.assertEqual(self.command("merge")[0], 1)
        self.github.statuses[0]["creator"]["id"] = 301
        self.github.statuses[0]["description"] = "Legacy success"
        self.assertEqual(self.command("merge")[0], 1)
        self.assertEqual(self.github.merges, [])

    def test_weakened_protections_and_missing_api_access_block_merge(self):
        self.open()
        self.report("success")
        self.github.failure = ("rules/branches/main", None)
        self.assertEqual(self.command("merge")[0], 2)
        self.github.failure = None
        self.github.rules[3]["parameters"]["allowed_merge_methods"].append("squash")
        self.assertEqual(self.command("merge")[0], 1)
        self.assertEqual(self.github.merges, [])

    def test_infrastructure_failure_reports_error_and_cannot_merge(self):
        self.open()
        self.env["VALIDATION_OUTCOME"] = "infrastructure"
        self.report("error", 1)
        self.assertEqual(self.command("merge")[0], 1)
        self.assertEqual(self.github.merges, [])

    def test_unavailable_api_does_not_publish_a_status(self):
        self.github.failure = ("pulls/74", None)
        self.assertEqual(self.command("open")[0], 2)
        self.assertEqual(self.github.statuses, [])
        self.github.failure = None
        self.open()
        self.github.failure = (f"statuses/{HEAD}", "POST")
        self.assertEqual(self.command("report")[0], 2)
        self.assertEqual(self.github.statuses[0]["state"], "pending")


if __name__ == "__main__":
    unittest.main()
