#!/usr/bin/env python3
import base64
import importlib.util
import json
import sys
import unittest
from pathlib import Path

root = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(root / "scripts"))
spec = importlib.util.spec_from_file_location("governance", root / "scripts/manage-governance.py")
g = importlib.util.module_from_spec(spec)
spec.loader.exec_module(g)
PIN = "a" * 40


class InventoryTests(unittest.TestCase):
    def config(self):
        inv = json.loads((root / "governance/repositories.json").read_text())
        policy = json.loads((root / "governance/actions-policy.json").read_text())
        return inv, policy

    def test_inventory(self):
        inv, policy = self.config()
        repos, admitted = g.load_config(inv, policy)
        self.assertGreaterEqual(len(repos), len(admitted))
        self.assertEqual(set(admitted), {name for name, spec in repos.items() if spec["stage"] == "pilot"})
        repos["affn"]["id"] = repos["qtty"]["id"]
        with self.assertRaises(g.AuditError):
            g.load_config(inv, policy)

    def test_policy_drift(self):
        inv, policy = self.config()
        policy["targets"][0]["repositories"]["affn"] = 1
        with self.assertRaises(g.AuditError):
            g.load_config(inv, policy)

    def test_discovery_rename_archive_and_unknown(self):
        repos = {"old": {"id": 1, "profile": "rust", "stage": "candidate"},
                 "missing": {"id": 2, "profile": "rust", "stage": "candidate"},
                 "archived": {"id": 3, "profile": "rust", "stage": "candidate"}}
        def item(name, rid, archived=False):
            return {"name": name, "id": rid, "archived": archived, "default_branch": "main", "visibility": "public"}
        result = g.reconcile(repos, [item("new", 1), item("archived", 3, True), item("old", 4)])
        self.assertEqual({r["id"]: r["inventory_state"] for r in result},
                         {1: "renamed", 2: "missing", 3: "archived", 4: "unmanaged"})

    def test_readiness(self):
        row = {"name": "qtty", "id": 1, "stage": "pilot", "inventory_state": "eligible"}
        files = {
            "": [".github", ".gitmodules"],
            ".github": ["CODEOWNERS", "devops", "governance.json", "required-checks.json", "workflows"],
            ".github/workflows": ["commitizen.yml"],
            ".github/required-checks.json": '["CI"]',
            ".github/workflows/commitizen.yml": "on:\n  pull_request_target:\n    branches: [main]\n  uses: Siderust/DevOps/.github/workflows/governance-shared.yml@" + PIN,
            ".github/devops": {"submodule_git_url": "https://github.com/Siderust/DevOps.git", "sha": PIN},
        }
        def read(endpoint):
            if endpoint.endswith("/commits/main"):
                return {"sha": PIN}
            path = endpoint.split("/contents", 1)[1].split("?", 1)[0].lstrip("/")
            data = files[path]
            if isinstance(data, list):
                return [{"name": n} for n in data]
            if isinstance(data, str):
                return {"encoding": "base64", "content": base64.b64encode(data.encode()).decode()}
            return data
        admitted = {"qtty": ".github/workflows/commitizen.yml"}
        result = g.readiness(row, admitted, read)
        self.assertEqual(result["blockers"], [])
        self.assertEqual(result["static_readiness"], "review-required")
        self.assertEqual(result["admin_state"], "not-verified")
        files[".github/devops"]["sha"] = "b" * 40
        result = g.readiness(row, admitted, read)
        self.assertIn("canonical DevOps gitlink and caller pin do not match", result["blockers"])
        files[".github"].remove("required-checks.json")
        result = g.readiness(row, {}, read)
        self.assertIn("missing required-checks declaration", result["blockers"])
        self.assertIn("not admitted to Actions policy", result["blockers"])


    def test_admin_audit_reports_missing_and_wrong_status(self):
        row = {"name": "qtty", "id": 1, "stage": "pilot", "inventory_state": "eligible", "blockers": []}
        responses = {
            "environments?per_page=100": {"total_count": 1, "environments": [{"name": "governance-status"}]},
            "environments/governance-status": {"deployment_branch_policy": {"custom_branch_policies": True}},
            "environments/governance-status/deployment-branch-policies": {"total_count": 1, "branch_policies": [{"name": "main", "type": "branch"}]},
            "environments/governance-status/secrets?per_page=100": {"total_count": 1, "secrets": [{"name": "GOVERNANCE_STATUS_APP_KEY"}]},
            "actions/variables?per_page=100": {"total_count": 3, "variables": [{"name": "GOVERNANCE_STATUS_APP_ID", "value": "10"}, {"name": "GOVERNANCE_MERGE_APP_ID", "value": "20"}, {"name": "GOVERNANCE_STATUS_BOT_ID", "value": "30"}]},
            "rules/branches/main": [{"type": "update"}, {"type": "required_status_checks", "parameters": {"strict_required_status_checks_policy": True, "required_status_checks": [{"context": "siderust/governance", "integration_id": 99}]}}],
        }
        def read(endpoint):
            return responses[endpoint.removeprefix("repos/Siderust/qtty/")]
        result = g.admin_readiness(row, read)
        self.assertIn("missing environment governance-merge", result["blockers"])
        self.assertIn("missing effective App-bound status rule", result["blockers"])
        self.assertEqual(result["admin_state"], "partial-audit")
        responses["environments?per_page=100"]["total_count"] = 2
        with self.assertRaises(g.AuditError):
            g.admin_readiness(row, read)


if __name__ == "__main__":
    unittest.main()
