#!/usr/bin/env python3
"""Read-only inventory and readiness audit. No credentials or writes are accepted."""
import argparse
import base64
import json
import re
import subprocess
import sys
from pathlib import Path
from urllib.parse import quote

import governance_provision as provision

ROOT = Path(__file__).resolve().parents[1]
PROFILES = {"rust", "cpp", "python", "javascript", "data", "documentation", "infrastructure"}
STAGES = {"candidate", "pilot", "excluded"}
PIN = re.compile(r"^\s*uses:\s*Siderust/DevOps/\.github/workflows/governance-shared\.yml@([0-9a-f]{40})\s*(?:#.*)?$", re.M)
LOCAL = re.compile(r"^\s*uses:\s*\./\.github/workflows/governance-shared\.yml\s*(?:#.*)?$", re.M)


class AuditError(Exception):
    pass


def api(endpoint, paginate=False, accept=None):
    args = ["gh", "api", "--hostname", "github.com", "-H",
            "X-GitHub-Api-Version: 2026-03-10"]
    if accept:
        args += ["-H", "Accept: " + accept]
    if paginate:
        args += ["--paginate"]
    proc = subprocess.run(args + [endpoint], capture_output=True, text=True)
    if proc.returncode:
        # Do not echo arbitrary API output or credentials.
        raise AuditError("GitHub read failed: " + endpoint)
    try:
        if not paginate:
            return json.loads(proc.stdout)
        # gh versions without --slurp concatenate complete JSON pages.
        decoder = json.JSONDecoder()
        remaining = proc.stdout.lstrip()
        items = []
        while remaining:
            page, end = decoder.raw_decode(remaining)
            if not isinstance(page, list):
                raise ValueError("unexpected page")
            items.extend(page)
            remaining = remaining[end:].lstrip()
        if not proc.stdout.strip():
            raise ValueError("missing pages")
        return items
    except (ValueError, TypeError) as exc:
        raise AuditError("Invalid response: " + endpoint) from exc


def load_config(inventory, policy):
    if inventory.get("organization") != "Siderust" or policy.get("organization") != "Siderust":
        raise AuditError("Unexpected organization")
    repos = inventory["repositories"]
    ids = set()
    for name, spec in repos.items():
        if not re.fullmatch(r"[a-zA-Z0-9_.-]+", name):
            raise AuditError("Invalid repository name")
        rid = spec.get("id")
        if type(rid) is not int or rid <= 0 or rid in ids:
            raise AuditError("Invalid or duplicate repository ID")
        ids.add(rid)
        if spec.get("profile") not in PROFILES or spec.get("stage") not in STAGES:
            raise AuditError("Invalid repository profile or stage")
    admitted = {}
    for target in policy["targets"]:
        path = target["workflow"]
        if not re.fullmatch(r"\.github/workflows/[a-zA-Z0-9_-]+\.ya?ml", path):
            raise AuditError("Invalid policy workflow path")
        for name, rid in target["repositories"].items():
            if name in admitted or name not in repos or repos[name]["id"] != rid or repos[name]["stage"] != "pilot":
                raise AuditError("Policy allowlist does not match enrolled inventory: " + name)
            admitted[name] = path
    if set(admitted) != {name for name, spec in repos.items() if spec["stage"] == "pilot"}:
        raise AuditError("Pilot inventory and policy allowlist differ")
    return repos, admitted


def reconcile(repos, live):
    by_id = {}
    for item in live:
        rid = item["id"]
        if rid in by_id:
            raise AuditError("Duplicate repository identity in API inventory")
        by_id[rid] = item
    report = []
    for name, spec in sorted(repos.items()):
        row = dict(name=name, **spec)
        item = by_id.pop(spec["id"], None)
        if item is None:
            row["inventory_state"] = "missing"
        else:
            row["actual_name"] = item["name"]
            row["default_branch"] = item["default_branch"]
            row["visibility"] = item["visibility"]
            row["archived"] = item["archived"]
            row["inventory_state"] = ("renamed" if item["name"] != name else
                                      "archived" if item["archived"] else
                                      "eligible" if item["visibility"] == "public" and item["default_branch"] == "main" else
                                      "review-required")
        report.append(row)
    for rid, item in sorted(by_id.items()):
        report.append({"name": item["name"], "id": rid, "stage": "unmanaged",
                       "inventory_state": "unmanaged", "default_branch": item["default_branch"],
                       "visibility": item["visibility"], "archived": item["archived"]})
    return report


def readiness(row, admitted, read=api):
    row = dict(row)
    blockers = []
    row["blockers"] = blockers
    row["admin_state"] = "not-verified"
    if row["inventory_state"] != "eligible" or row["stage"] == "excluded":
        blockers.append("repository identity or enrollment requires review")
        return row
    name = row["name"]
    base = "repos/Siderust/" + quote(name, safe="")
    # Resolve once so every file inspection uses the same revision.
    sha = read(base + "/commits/main")["sha"]
    if not re.fullmatch("[0-9a-f]{40}", sha):
        raise AuditError("Invalid main SHA")
    row["main_sha"] = sha

    def contents(path):
        return read(base + "/contents" + ("/" + path if path else "") + "?ref=" + sha)

    def names(path):
        data = contents(path)
        if not isinstance(data, list):
            raise AuditError("Expected directory: " + path)
        return {entry["name"] for entry in data}

    def file_text(path):
        item = contents(path)
        if item.get("encoding") != "base64":
            raise AuditError("Unsupported file encoding: " + path)
        return base64.b64decode(item["content"]).decode("utf-8")

    root = names("")
    if ".github" not in root:
        blockers.append("missing .github directory")
        return row
    github = names(".github")
    workflows = names(".github/workflows") if "workflows" in github else set()
    path = admitted.get(name, ".github/workflows/commitizen.yml")
    row["workflow"] = path
    row["workflow_admitted"] = name in admitted
    if not row["workflow_admitted"]:
        blockers.append("not admitted to Actions policy")
    if "CODEOWNERS" not in github:
        blockers.append("missing .github/CODEOWNERS")
    else:
        row["codeowners_present"] = True
    check_path = "governance/required-checks.json" if name == "DevOps" else ".github/required-checks.json"
    checks_exist = ("governance" in root and "required-checks.json" in names("governance")
                    if name == "DevOps" else "required-checks.json" in github)
    if not checks_exist:
        blockers.append("missing required-checks declaration")
    else:
        try:
            checks = json.loads(file_text(check_path))
            if not isinstance(checks, list) or not checks or any(not isinstance(x, str) or not x.strip() or x == "siderust/governance" for x in checks) or len(checks) != len(set(checks)):
                raise ValueError("invalid checks")
            row["declared_checks"] = checks
        except ValueError:
            blockers.append("invalid required-checks declaration")
    if path.rsplit("/", 1)[-1] not in workflows:
        blockers.append("missing governance caller")
        return row
    source = file_text(path)
    if not re.search(r"^\s*pull_request_target\s*:", source, re.M):
        blockers.append("trusted event not detected")
    if name == "DevOps":
        if not LOCAL.search(source) or "governance-shared.yml" not in workflows:
            blockers.append("local reusable workflow reference not detected")
    else:
        if "governance.json" not in github:
            blockers.append("missing governance policy")
        if "devops" not in github or ".gitmodules" not in root:
            blockers.append("missing DevOps gitlink or .gitmodules")
        else:
            link = contents(".github/devops")
            match = PIN.search(source)
            if link.get("submodule_git_url") != "https://github.com/Siderust/DevOps.git" or not match or match.group(1) != link.get("sha"):
                blockers.append("canonical DevOps gitlink and caller pin do not match")
            else:
                row["devops_pin"] = match.group(1)
    # Static pattern checks are not a security review or proof of execution.
    row["static_readiness"] = "blocked" if blockers else "review-required"
    return row


def admin_readiness(row, read=api):
    row = dict(row)
    row["blockers"] = list(row["blockers"])
    if row["inventory_state"] != "eligible" or row["stage"] == "excluded":
        return row
    base = "repos/Siderust/" + quote(row["name"], safe="")
    blocked = row["blockers"]
    response = read(base + "/environments?per_page=100")
    environments = response["environments"]
    if response["total_count"] != len(environments):
        raise AuditError("Environment inventory incomplete")
    by_name = {item["name"]: item for item in environments}
    for kind in ("status", "merge"):
        name = "governance-" + kind
        if name not in by_name:
            blocked.append("missing environment " + name)
            continue
        env = read(base + "/environments/" + name)
        branches = read(base + "/environments/" + name + "/deployment-branch-policies")
        policies = branches["branch_policies"]
        if not (env.get("deployment_branch_policy") or {}).get("custom_branch_policies") or branches["total_count"] != 1 or len(policies) != 1 or policies[0]["name"] != "main" or policies[0]["type"] != "branch":
            blocked.append("environment not restricted to main: " + name)
        if kind == "merge":
            reviewers = [p for p in env["protection_rules"] if p["type"] == "required_reviewers"]
            if not any(p.get("prevent_self_review") and p.get("reviewers") for p in reviewers):
                blocked.append("missing independent merge approval configuration")
            if env.get("can_admins_bypass") is not False:
                blocked.append("merge admin bypass not verified disabled")
        # List metadata only, never retrieve or print secret values.
        listing = read(base + "/environments/" + name + "/secrets?per_page=100")
        if listing["total_count"] > len(listing["secrets"]):
            blocked.append("secret inventory incomplete: " + name)
        if "GOVERNANCE_" + kind.upper() + "_APP_KEY" not in {s["name"] for s in listing["secrets"]}:
            blocked.append("missing environment secret: " + name)
    variables = read(base + "/actions/variables?per_page=100")
    if variables["total_count"] != len(variables["variables"]):
        raise AuditError("Variable inventory incomplete")
    ids = {x["name"]: x["value"] for x in variables["variables"]
           if x["name"] in ("GOVERNANCE_STATUS_APP_ID", "GOVERNANCE_MERGE_APP_ID")}
    if len(ids) != 2 or any(not re.fullmatch("[1-9][0-9]*", v) for v in ids.values()) or len(set(ids.values())) != 2:
        blocked.append("missing or invalid separate App IDs")
    bot_ids = [x["value"] for x in variables["variables"] if x["name"] == "GOVERNANCE_STATUS_BOT_ID"]
    if len(bot_ids) != 1 or not re.fullmatch("[1-9][0-9]*", bot_ids[0]):
        blocked.append("missing or invalid status App bot ID")
    rules = read(base + "/rules/branches/main")
    if not any(x["type"] == "update" for x in rules):
        blocked.append("missing effective update restriction")
    expected = ids.get("GOVERNANCE_STATUS_APP_ID", "")
    if not any(x["type"] == "required_status_checks" and x["parameters"].get("strict_required_status_checks_policy") and
               any(c["context"] == "siderust/governance" and str(c.get("integration_id")) == expected
                   for c in x["parameters"].get("required_status_checks", [])) for x in rules):
        blocked.append("missing effective App-bound status rule")
    # Separate identities are not sufficient: verify actual App installations and
    # permissions independently before any provisioning.
    row["admin_state"] = "partial-audit"
    row["blockers"] = blocked
    return row


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    for flag in ("discover", "check", "dry-run"):
        mode.add_argument("--" + flag, action="store_true")
    mode.add_argument("--apply", type=Path, metavar="REVIEWED_PLAN")
    parser.add_argument("--provision", action="store_true", help="Plan administrative provisioning with --dry-run or --check")
    parser.add_argument("--status-key", type=Path)
    parser.add_argument("--merge-key", type=Path)
    parser.add_argument("--repo", help="Repository name or Siderust/name")
    parser.add_argument("--admin", action="store_true", help="Read environment, variable and branch rule metadata")
    args = parser.parse_args()
    if (args.status_key or args.merge_key) and not args.apply:
        parser.error("Private keys are accepted only with --apply")
    if args.provision and not (args.dry_run or args.check):
        parser.error("--provision requires --dry-run or --check")
    inventory = json.loads((ROOT / "governance/repositories.json").read_text())
    policy = json.loads((ROOT / "governance/actions-policy.json").read_text())
    repos, admitted = load_config(inventory, policy)
    rows = reconcile(repos, api("orgs/Siderust/repos?type=all&per_page=100", paginate=True))
    if args.repo:
        name = args.repo.removeprefix("Siderust/")
        rows = [row for row in rows if row["name"] == name or row.get("actual_name") == name]
        if len(rows) != 1:
            raise AuditError("Repository selection did not identify exactly one entry")
    if args.provision or args.apply:
        if not args.repo:
            rows = [row for row in rows if row["stage"] == "pilot"]
        if not rows:
            raise AuditError("No enrolled repositories selected")
        config = inventory.get("provisioning", {})
        provision.validate_config(config, repos)
        def plan():
            apps = provision.app_inventory(api)
            reports = [provision.plan_repository(readiness(row, admitted), config.get(row["name"]), apps, api, ROOT)
                       for row in rows]
            return {"organization": "Siderust", "schema": 1, "apps": apps, "repositories": reports}
        planned = plan()
        if args.apply:
            reviewed = json.loads(args.apply.read_text())
            if planned != reviewed:
                raise AuditError("Live state or inputs changed; review a new plan")
            provision.apply(planned, {"status": args.status_key, "merge": args.merge_key})
            observed = plan()
            provision.verify_applied(planned, observed)
            print(json.dumps(observed, indent=2, sort_keys=True))
            return 0
        print(json.dumps(planned, indent=2, sort_keys=True))
        if args.check:
            return 1 if any(row["blockers"] or row["operations"] or row.get("merge_key_pending") for row in planned["repositories"]) else 0
        return 0
    if not args.discover:
        audited = []
        for row in rows:
            try:
                result = readiness(row, admitted)
                if args.admin:
                    try:
                        result = admin_readiness(result)
                    except (AuditError, KeyError, TypeError, ValueError):
                        result["admin_state"] = "read-incomplete"
                        result["blockers"].append("administrative audit incomplete")
            except (AuditError, KeyError, TypeError, ValueError):
                result = dict(row, admin_state="not-verified", blockers=["repository inspection incomplete"])
            audited.append(result)
        rows = audited
    # Deliberately never reports 'active': live App identity, policy, reviewers,
    # dependencies and actual workflows must be independently verified.
    report = {"organization": "Siderust", "mode": "discover" if args.discover else "dry-run" if args.dry_run else "check",
              "administrative_writes": False, "repositories": rows}
    if args.dry_run:
        report["plan_kind"] = "readiness-only; not executable"
    print(json.dumps(report, indent=2, sort_keys=True))
    if args.discover or args.dry_run:
        return 0
    return 2 if any(r["inventory_state"] != "eligible" or r.get("blockers") or (args.admin and r["admin_state"] != "verified") for r in rows) else 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (AuditError, provision.ProvisionError, OSError, KeyError, TypeError, ValueError) as exc:
        print("Governance audit failed: " + str(exc), file=sys.stderr)
        sys.exit(2)
