import importlib.util
from io import BytesIO
from unittest.mock import patch
from pathlib import Path
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("provision", ROOT / "scripts/governance_provision.py")
p = importlib.util.module_from_spec(spec)
spec.loader.exec_module(p)


class ProvisionTests(unittest.TestCase):
    def setUp(self):
        self.apps = {kind: {"id": number, "configuration_verified": True,
                            "installation_verified": True, "installation_id": number}
                     for number, kind in enumerate(p.APPS, 1)}
        self.apps["status"]["bot_id"] = 101
        self.row = {"name": "qtty", "id": 3, "main_sha": "a" * 40, "blockers": [],
                    "stage": "pilot", "inventory_state": "eligible", "declared_checks": ["CI"]}
        self.config = {"review_team": "reviewers", "release_team": "releasers", "audited_main_sha": "a" * 40}

    def read(self, endpoint, paginate=False, accept=None):
        if endpoint == "repos/Siderust/qtty":
            return {"permissions": {"admin": True}}
        if endpoint.endswith("/members?per_page=100"):
            return [{"id": number, "type": "User"} for number in (4, 5)]
        if "/teams/" in endpoint:
            if "/repos/" in endpoint:
                self.assertEqual(accept, p.TEAM_REPOSITORY_MEDIA)
            return {"id": 6, "permissions": {"push": True}}
        if "/check-runs?" in endpoint:
            return {"total_count": 1, "check_runs": [
                {"name": "CI", "conclusion": "success", "app": {"id": 30, "slug": "github-actions"}}]}
        if "includes_parents=true" in endpoint:
            return [{"name": "Unrelated"}]
        for key in ("environments", "variables"):
            if f"/{key}?" in endpoint:
                return {"total_count": 0, key: []}
        raise AssertionError(endpoint)

    def test_plans_environment_creation_and_only_disabled_rulesets(self):
        row = p.plan_repository(self.row, self.config, self.apps, self.read, ROOT)
        self.assertEqual(row["blockers"], [])
        self.assertEqual(len(row["operations"]), 11)
        self.assertEqual(sum(op["after"].get("enforcement") == "disabled" for op in row["operations"]), 4)
        self.assertFalse(any(op["secret"] for op in row["operations"]))
        self.assertIn({"name": "GOVERNANCE_STATUS_BOT_ID", "value": "101"},
                      [op["after"] for op in row["operations"]])
        self.assertTrue(any(op["after"].get("type") == "branch" for op in row["operations"]))

    def test_missing_installation_and_missing_reviewers_block(self):
        self.apps["status"]["installation_verified"] = False
        def read(endpoint, paginate=False, accept=None):
            if "/members?" in endpoint:
                return [{"id": 7, "type": "User"}]
            return self.read(endpoint, paginate, accept)
        row = p.plan_repository(self.row, self.config, self.apps, read, ROOT)
        self.assertTrue(any("status App" in item for item in row["blockers"]))
        self.assertTrue(any("review team" in item for item in row["blockers"]))
        with self.assertRaises(p.ProvisionError):
            p.apply({"repositories": [row]}, {}, execute=lambda *args: self.fail("unexpected write"))

    def test_partial_apply_stops_and_never_puts_key_in_arguments(self):
        with tempfile.TemporaryDirectory() as tmp:
            key = Path(tmp) / "key.pem"
            key.write_bytes(b"fixture")
            first = p.operation("ADD_SECRET", "repos/Siderust/qtty/environments/governance-status",
                                secret="GOVERNANCE_STATUS_APP_KEY")
            second = p.operation("POST", "repos/Siderust/qtty/actions/variables", after={"name": "fixture"})
            row = {"name": "qtty", "operations": [first, second, second], "blockers": []}
            calls = []
            def execute(args, **kwargs):
                calls.append(args)
                if len(calls) == 1:
                    self.assertNotIn("fixture", args)
                    self.assertEqual(kwargs["stdin"].read(), b"fixture")
                else:
                    raise p.ProvisionError("denied")
            with self.assertRaisesRegex(p.ProvisionError, "some earlier operations"):
                p.apply({"repositories": [row], "apps": self.apps}, {"status": key},
                        execute=execute, verify=lambda *_: None)
            self.assertEqual(len(calls), 2)

    def test_verify_detects_unapplied_operation(self):
        operation = p.operation("POST", "test", after={})
        row = {"name": "qtty", "id": 1, "main_sha": "a" * 40, "operations": [operation], "blockers": []}
        before = {"apps": self.apps, "repositories": [row]}
        with self.assertRaises(p.ProvisionError):
            p.verify_applied(before, before)
        p.verify_applied(before, {"apps": self.apps, "repositories": [dict(row, operations=[])]})

    def test_noop_apply_needs_no_keys_or_writes(self):
        p.apply({"repositories": [{"operations": [], "blockers": []}]}, {},
                verify=lambda *args: self.fail("unexpected credential read"))

    def test_app_read_uses_bearer_and_refuses_redirects(self):
        with patch.object(p, "build_opener") as factory:
            opener = factory.return_value
            opener.open.return_value = BytesIO(b'{"id": 7}')
            self.assertEqual(p.read_as_app("app", "fixture"), {"id": 7})
            self.assertIsInstance(factory.call_args.args[0], p.NoRedirect)
            request = opener.open.call_args.args[0]
            self.assertEqual(request.full_url, "https://api.github.com/app")
            self.assertEqual(request.headers["Authorization"], "Bearer fixture")

    def test_key_verification_rejects_missing_path(self):
        with self.assertRaisesRegex(p.ProvisionError, "private-key path"):
            p.verify_keys_and_coverage(self.apps, ["qtty"], {"status": None})

    def test_app_inventory_distinguishes_public_app_from_installation(self):
        def read(endpoint):
            if "/installations?" in endpoint:
                return {"total_count": 1, "installations": [
                    {"app_id": 2, "id": 9, "repository_selection": "all", "permissions": p.APPS["merge"][1]}]}
            if endpoint.startswith("users/"):
                return {"id": 101, "login": "siderust-governance-status[bot]", "type": "Bot"}
            kind = "merge" if endpoint.endswith("merge") else "status"
            return {"id": self.apps[kind]["id"], "owner": {"login": "Siderust"}, "permissions": p.APPS[kind][1]}
        apps = p.app_inventory(read)
        self.assertIsNone(apps["status"]["installation_id"])
        self.assertFalse(apps["merge"]["installation_verified"])
        self.assertEqual(apps["merge"]["selection"], "all")


if __name__ == "__main__":
    unittest.main()
