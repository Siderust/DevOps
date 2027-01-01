"""Plan GitHub governance provisioning without activating blocking rules."""
import base64
import json
from pathlib import Path
import subprocess
import time
from urllib.error import URLError
from urllib.request import HTTPRedirectHandler, Request, build_opener

ORG = "Siderust"
APPS = {
    "status": ("siderust-governance-status", {"statuses": "write", "metadata": "read"}),
    "merge": ("siderust-governance-merge", {"contents": "write", "pull_requests": "read", "metadata": "read"}),
}
TEAM_REPOSITORY_MEDIA = "application/vnd.github.v3.repository+json"
ENV_POLICY = {"protected_branches": False, "custom_branch_policies": True}
MAIN = {"name": "main", "type": "branch"}
API = ["gh", "api", "--hostname", "github.com", "-H", "X-GitHub-Api-Version: 2026-03-10"]


class ProvisionError(Exception):
    pass


def paginate_object(read, endpoint, key):
    items = []
    for page in range(1, 1001):
        result = read(f"{endpoint}?per_page=100&page={page}")
        items.extend(result[key])
        if len(items) == result["total_count"]:
            return items
        if not result[key] or len(items) > result["total_count"]:
            break
    raise ProvisionError("Incomplete inventory: " + endpoint)


def app_inventory(read):
    installed = paginate_object(read, f"orgs/{ORG}/installations", "installations")
    result = {}
    for kind, (slug, permissions) in APPS.items():
        app = read("apps/" + slug)
        matches = [item for item in installed if item["app_id"] == app["id"]]
        installation = matches[0] if len(matches) == 1 else None
        result[kind] = {
            "id": app["id"], "slug": slug,
            "configuration_verified": app["owner"]["login"] == ORG and app["permissions"] == permissions,
            "installation_id": installation["id"] if installation else None,
            "selection": installation["repository_selection"] if installation else None,
            "installation_verified": bool(installation and not installation.get("suspended_at") and
                                          installation["permissions"] == permissions and
                                          installation["repository_selection"] == "selected"),
        }
        if kind == "status":
            bot = read(f"users/{slug}%5Bbot%5D")
            if bot["login"] != f"{slug}[bot]" or bot["type"] != "Bot" or bot["id"] <= 0:
                raise ProvisionError("Could not verify the status App bot identity")
            result[kind]["bot_id"] = bot["id"]
    return result


def operation(method, endpoint, before=None, after=None, secret=None):
    return {"method": method, "endpoint": endpoint, "before": before, "after": after, "secret": secret}


def plan_repository(row, spec, apps, read, root):
    name = row["name"]
    base = f"repos/{ORG}/{name}"
    blockers = list(row["blockers"])
    changes = []
    report = {"name": name, "id": row["id"], "main_sha": row.get("main_sha"),
              "blockers": blockers, "operations": changes, "activation": "separate review required"}
    if row["stage"] != "pilot":
        blockers.append("repository is not enrolled for provisioning")
        return report
    for kind, app in apps.items():
        if not (app["configuration_verified"] and app["installation_verified"]):
            blockers.append(f"{kind} App ownership, least privilege and selected installation required")
    if row["inventory_state"] != "eligible" or spec is None:
        blockers.append("missing explicit provisioning configuration or eligible repository identity")
        return report
    if not read(base).get("permissions", {}).get("admin"):
        blockers.append("repository administration permission required")
    trusted = spec.get("audited_main_sha")
    if not trusted or trusted != row.get("main_sha"):
        blockers.append("current main revision requires a recorded workflow security review")

    team = spec.get("review_team")
    review_id = None
    if team:
        identity = read(f"orgs/{ORG}/teams/{team}")
        members = read(f"orgs/{ORG}/teams/{team}/members?per_page=100", paginate=True)
        team_repo = read(f"orgs/{ORG}/teams/{team}/repos/{ORG}/{name}", accept=TEAM_REPOSITORY_MEDIA)
        permission = team_repo["permissions"]
        if len({member["id"] for member in members if member["type"] == "User"}) >= 2 and (
                permission.get("push") or permission.get("maintain") or permission.get("admin")):
            review_id = identity["id"]
    if review_id is None:
        blockers.append("review team with at least two people and repository write access required")

    environments = {e["name"]: e for e in paginate_object(read, base + "/environments", "environments")}
    variables = {v["name"]: v["value"] for v in paginate_object(read, base + "/actions/variables", "variables")}
    for kind, app in apps.items():
        env_name = "governance-" + kind
        endpoint = base + "/environments/" + env_name
        existing = environments.get(env_name)
        ready_for_key = False
        if existing is None:
            if kind == "status" or review_id is not None:
                reviewers = [] if kind == "status" else [{"type": "Team", "id": review_id}]
                desired = {"wait_timer": 0, "deployment_branch_policy": ENV_POLICY,
                           "reviewers": reviewers, "prevent_self_review": kind == "merge"}
                changes.append(operation("PUT", endpoint, after=desired))
                changes.append(operation("POST", endpoint + "/deployment-branch-policies", after=MAIN))
        else:
            env = read(endpoint)
            branches = paginate_object(read, endpoint + "/deployment-branch-policies", "branch_policies") if (
                env.get("deployment_branch_policy") == ENV_POLICY) else None
            if branches == []:
                changes.append(operation("POST", endpoint + "/deployment-branch-policies", after=MAIN))
            if branches is None or any({k: p[k] for k in MAIN} != MAIN for p in branches) or len(branches) > 1:
                blockers.append(f"{env_name} has conflicting deployment restrictions")
            actual = [r for r in env["protection_rules"] if r["type"] != "branch_policy"]
            if kind == "status":
                ready_for_key = branches not in (None, []) and len(branches) == 1 and not actual
                if actual:
                    blockers.append("governance-status has unrelated protection rules")
            else:
                approved_team = [{"type": "Team", "id": review_id}]
                if len(actual) == 1 and actual[0]["type"] == "required_reviewers":
                    observed = [{"type": r["type"], "id": r["reviewer"]["id"]} for r in actual[0]["reviewers"]]
                    ready_for_key = (branches not in (None, []) and len(branches) == 1 and
                                     actual[0]["prevent_self_review"] and observed == approved_team and
                                     env.get("can_admins_bypass") is False)
                if not ready_for_key:
                    report["merge_key_pending"] = "independent reviewers and disabled admin bypass must be verified"
            ready_for_key = ready_for_key and branches is not None and all(
                {k: p[k] for k in MAIN} == MAIN for p in branches)
        variable = "GOVERNANCE_" + kind.upper() + "_APP_ID"
        value = str(app["id"])
        if variable not in variables:
            changes.append(operation("POST", base + "/actions/variables", after={"name": variable, "value": value}))
        elif variables[variable] != value:
            blockers.append("existing App ID differs: " + variable)
        if ready_for_key:
            secret = "GOVERNANCE_" + kind.upper() + "_APP_KEY"
            listing = paginate_object(read, endpoint + "/secrets", "secrets")
            if secret not in {item["name"] for item in listing}:
                changes.append(operation("ADD_SECRET", endpoint, secret=secret))
    bot_variable = "GOVERNANCE_STATUS_BOT_ID"
    bot_value = str(apps["status"]["bot_id"])
    if bot_variable not in variables:
        changes.append(operation("POST", base + "/actions/variables",
                                 after={"name": bot_variable, "value": bot_value}))
    elif variables[bot_variable] != bot_value:
        blockers.append("existing status App bot ID differs")
    plan_controls(base, row, spec, apps, read, root, report)
    return report


def run_private(args, **kwargs):
    proc = subprocess.run(args, stdout=subprocess.PIPE, stderr=subprocess.PIPE, **kwargs)
    if proc.returncode:
        raise ProvisionError("GitHub or key verification command failed")
    return proc.stdout


def app_jwt(app_id, path):
    def encode(data):
        return base64.urlsafe_b64encode(data).rstrip(b"=")
    now = int(time.time())
    claims = {"iat": now - 60, "exp": now + 300, "iss": str(app_id)}
    unsigned = encode(b'{"alg":"RS256","typ":"JWT"}') + b"." + encode(json.dumps(claims).encode())
    signature = run_private(["openssl", "dgst", "-sha256", "-sign", str(path)], input=unsigned)
    return (unsigned + b"." + encode(signature)).decode("ascii")


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


def read_as_app(endpoint, jwt):
    # GitHub requires Bearer authentication for App JWTs.
    request = Request("https://api.github.com/" + endpoint, headers={
        "Authorization": "Bearer " + jwt, "X-GitHub-Api-Version": "2026-03-10",
        "Accept": "application/vnd.github+json",
    })
    try:
        with build_opener(NoRedirect()).open(request, timeout=15) as result:
            return json.load(result)
    except URLError as exc:
        raise ProvisionError("App authentication or installation read failed: " + endpoint) from exc


def verify_keys_and_coverage(apps, names, key_paths):
    for kind, app in apps.items():
        local = key_paths[kind]
        if local is None or not local.is_file():
            raise ProvisionError(f"Local {kind} private-key path is required for application")
        jwt = app_jwt(app["id"], local)
        for name in names:
            endpoint = f"repos/{ORG}/{name}/installation"
            response = read_as_app(endpoint, jwt)
            if (response["id"] != app["installation_id"] or response["app_id"] != app["id"] or
                    response.get("suspended_at") or response["repository_selection"] != "selected"):
                raise ProvisionError(f"{kind} App installation coverage does not match {name}")


def apply(plan, key_paths, execute=run_private, verify=verify_keys_and_coverage):
    rows = plan["repositories"]
    if any(row["blockers"] for row in rows):
        raise ProvisionError("Resolve plan blockers before applying")
    if not any(row["operations"] for row in rows):
        return
    verify(plan["apps"], [row["name"] for row in rows], key_paths)
    for row in rows:
        for change in row["operations"]:
            endpoint = change["endpoint"]
            try:
                if change["method"] == "ADD_SECRET":
                    name = change["secret"]
                    kind = "status" if name == "GOVERNANCE_STATUS_APP_KEY" else "merge"
                    with key_paths[kind].open("rb") as stream:
                        execute(["gh", "secret", "set", name, "--repo", f"{ORG}/{row['name']}",
                                 "--env", endpoint.rsplit("/", 1)[1]], stdin=stream)
                else:
                    execute(API + [endpoint, "--method", change["method"], "--input", "-"],
                            input=json.dumps(change["after"]).encode())
            except ProvisionError as exc:
                raise ProvisionError(f"Stopped at {endpoint}; some earlier operations may have succeeded. Replan.") from exc


def validate_config(config, repos):
    import re
    for name, spec in config.items():
        if name not in repos or repos[name]["stage"] != "pilot":
            raise ProvisionError("Provisioning configuration requires a pilot inventory entry")
        if set(spec) - {"review_team", "release_team", "audited_main_sha"}:
            raise ProvisionError("Unknown provisioning field")
        if not re.fullmatch("[0-9a-f]{40}", spec.get("audited_main_sha", "")):
            raise ProvisionError("Provisioning configuration requires an audited main SHA")
        for field in ("review_team", "release_team"):
            if field in spec and not re.fullmatch("[a-z0-9-]+", spec[field]):
                raise ProvisionError("Invalid organization team slug")


def verify_applied(before, after):
    """Newly available second-stage operations are allowed in the result."""
    if before["apps"] != after["apps"]:
        raise ProvisionError("App configuration changed during provisioning")
    for original, current in zip(before["repositories"], after["repositories"], strict=True):
        if (original["id"], original["main_sha"]) != (current["id"], current["main_sha"]):
            raise ProvisionError("Repository identity or audited branch changed during provisioning")
        for change in original["operations"]:
            if change in current["operations"]:
                raise ProvisionError("Could not verify applied operation: " + change["endpoint"])
        if current["blockers"]:
            raise ProvisionError("Post-application verification found repository blockers")


def plan_controls(base, row, spec, apps, read, root, report):
    """Stage owned rulesets disabled. Existing and inherited rules stay untouched."""
    blockers, changes = report["blockers"], report["operations"]
    release_team = spec.get("release_team")
    checks = row.get("declared_checks")
    if not release_team or not checks or not row.get("main_sha"):
        blockers.append("release team and observed CI checks required to stage rulesets")
        return
    team = read(f"orgs/{ORG}/teams/{release_team}")
    team_repo = read(f"orgs/{ORG}/teams/{release_team}/repos/{ORG}/{row['name']}", accept=TEAM_REPOSITORY_MEDIA)
    if not team_repo["permissions"].get("push"):
        blockers.append("release team lacks repository write access")
        return

    runs = paginate_object(read, base + "/commits/" + row["main_sha"] + "/check-runs", "check_runs")
    check_apps = [{run["app"]["id"] for run in runs if run["name"] == name and
                   run["conclusion"] == "success" and run["app"]["slug"] == "github-actions"} for name in checks]
    observed = set.union(*check_apps)
    if len(observed) != 1 or any(ids != observed for ids in check_apps):
        blockers.append("each required check must be observed succeeding from GitHub Actions on audited main")
        return
    desired = json.loads(run_private(["bash", str(root / "scripts/render-rulesets.sh"), "/dev/stdin",
                                      str(apps["status"]["id"]), str(observed.pop()),
                                      str(apps["merge"]["id"]), str(team["id"])],
                                     input=json.dumps(checks).encode()))
    report["activation_repository_settings"] = desired["repository"]
    report["activation_actions_settings"] = {"default_workflow_permissions": "read",
                                              "can_approve_pull_request_reviews": False}
    endpoint = base + "/rulesets"
    summaries = read(endpoint + "?includes_parents=true&per_page=100", paginate=True)
    for rule in desired["rulesets"]:
        matches = [item for item in summaries if item["name"] == rule["name"]]
        disabled = dict(rule, enforcement="disabled")
        if not matches:
            changes.append(operation("POST", endpoint, after=disabled))
            continue
        if len(matches) != 1 or matches[0]["source_type"] != "Repository" or matches[0]["source"] != base[6:]:
            blockers.append("managed ruleset name is ambiguous or inherited: " + rule["name"])
            continue
        stored = read(f"{endpoint}/{matches[0]['id']}")
        fields = {key: stored.get(key, [] if key == "bypass_actors" else None) for key in rule}
        if fields not in (rule, disabled):
            blockers.append("review existing ruleset drift: " + rule["name"])
