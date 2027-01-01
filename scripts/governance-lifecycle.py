#!/usr/bin/env python3
"""Authority for the serialized status publisher and merge admission."""

from dataclasses import dataclass
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys


CONTEXT = "siderust/governance"
SHA = r"[0-9a-f]{40}"
DIGEST = r"[0-9a-f]{64}"
NUMBER = r"[1-9][0-9]*"
RECEIPT = re.compile(rf"v2 pr=({NUMBER}) run=({NUMBER})\.({NUMBER}) snapshot=({DIGEST})")
LIFECYCLE_EVENTS = {
    "closed", "reopened", "base_ref_changed", "head_ref_force_pushed",
    "converted_to_draft", "ready_for_review",
}


class Obsolete(Exception):
    """The operation lost its claim on the current PR snapshot."""


class Blocked(Exception):
    """The integration prerequisites were not satisfied."""


def checked(value, pattern):
    if not isinstance(value, str) or not re.fullmatch(pattern, value):
        raise ValueError(f"Invalid value for {pattern}")
    return value


def api(endpoint, *, paginate=False, token=None, method=None, fields=None):
    command = ["gh", "api", endpoint]
    if paginate:
        command += ["--paginate", "--slurp"]
    if method:
        command += ["--method", method, "--input", "-"]
    env = os.environ | {"GH_TOKEN": token} if token else None
    data = json.dumps(fields) if fields is not None else None
    result = json.loads(subprocess.run(
        command, input=data, text=True, stdout=subprocess.PIPE, check=True, env=env,
    ).stdout)
    return [item for page in result for item in page] if paginate else result


def metadata(pr):
    return (
        pr["number"], pr["state"], pr["draft"], pr["title"], pr["body"],
        pr["base"]["ref"], checked(pr["base"]["sha"], SHA),
        checked(pr["head"]["sha"], SHA),
    )


@dataclass(frozen=True)
class Snapshot:
    pr: dict
    epoch: int

    @property
    def digest(self):
        message = json.dumps([*metadata(self.pr), self.epoch], ensure_ascii=True)
        return hashlib.sha256(message.encode()).hexdigest()


@dataclass(frozen=True)
class Receipt:
    pr: int
    run: int
    attempt: int
    snapshot: str

    @classmethod
    def parse(cls, description):
        match = RECEIPT.fullmatch(description or "")
        if match:
            pr, run, attempt, snapshot = match.groups()
            return cls(int(pr), int(run), int(attempt), snapshot)
        return None

    def __str__(self):
        return f"v2 pr={self.pr} run={self.run}.{self.attempt} snapshot={self.snapshot}"

    @property
    def generation(self):
        return self.run, self.attempt


class Governance:
    def __init__(self):
        repo = checked(os.environ["GITHUB_REPOSITORY"], r"[\w.-]+/[\w.-]+")
        self.repo = f"repos/{repo}"
        self.number = int(checked(os.environ["PR_NUMBER"], NUMBER))
        self.head = checked(os.environ["EVENT_HEAD"], SHA)
        self.base = checked(os.environ["APPROVED_BASE"], SHA)
        self.pr_url = f"{self.repo}/pulls/{self.number}"
        self.app_id = os.environ.get("STATUS_APP_ID")
        self.event = os.environ["GITHUB_EVENT_NAME"]

    def live_snapshot(self, *, match_event=False):
        pr = api(self.pr_url)
        actual = metadata(pr)
        if (pr["number"] != self.number or pr["state"] != "open"
                or pr["base"]["ref"] != "main" or pr["base"]["sha"] != self.base
                or pr["head"]["sha"] != self.head):
            raise Obsolete("PR is closed or its head or target changed")
        if match_event:
            event_pr = json.loads(Path(os.environ["GITHUB_EVENT_PATH"]).read_text())["pull_request"]
            if metadata(event_pr) != actual or event_pr["updated_at"] != pr["updated_at"]:
                raise Obsolete("PR no longer matches the triggering event")
        events = api(f"{self.repo}/issues/{self.number}/timeline?per_page=100", paginate=True)
        # Timeline IDs distinguish a reopen or retarget from an identical-looking
        # snapshot, even when both transitions happen in the same API timestamp.
        epoch = max((event["id"] for event in events if event["event"] in LIFECYCLE_EVENTS), default=0)
        same_pr = api(self.pr_url)
        if metadata(same_pr) != actual or same_pr["updated_at"] != pr["updated_at"]:
            raise Obsolete("PR changed while reading its lifecycle")
        return Snapshot(pr, epoch)

    def unique_head(self):
        # Commit statuses have repository + SHA scope. A status cannot express
        # different conclusions for two live PRs at the same head.
        pulls = api(f"{self.repo}/pulls?state=open&base=main&per_page=100", paginate=True)
        owners = {pr["number"] for pr in pulls if pr["head"]["sha"] == self.head}
        if owners != {self.number}:
            raise Obsolete("Head must identify exactly one open PR targeting main")

    def latest(self, *, protocol_only=False):
        bot = int(checked(os.environ.get("STATUS_BOT_ID"), NUMBER))
        statuses = api(f"{self.repo}/commits/{self.head}/statuses?per_page=100", paginate=True)
        for status in statuses:  # GitHub returns newest first.
            creator = status.get("creator") or {}
            if status["context"] == CONTEXT and creator.get("id") == bot and creator.get("type") == "Bot":
                receipt = Receipt.parse(status["description"])
                if receipt or not protocol_only:
                    return status, receipt
        return None, None

    def receipt(self, digest):
        return Receipt(self.number, int(checked(os.environ["GITHUB_RUN_NUMBER"], NUMBER)),
                       int(checked(os.environ["GITHUB_RUN_ATTEMPT"], NUMBER)), digest)

    def publish(self, state, receipt):
        token = os.environ["STATUS_TOKEN"]
        if not token:
            raise ValueError("Missing status App token")
        url = (f'{os.environ["GITHUB_SERVER_URL"]}/{os.environ["GITHUB_REPOSITORY"]}'
               f'/actions/runs/{checked(os.environ["GITHUB_RUN_ID"], NUMBER)}'
               f'/attempts/{receipt.attempt}')
        api(f"{self.repo}/statuses/{self.head}", method="POST", token=token,
            fields={"context": CONTEXT, "state": state, "description": str(receipt), "target_url": url})

    def assert_snapshot(self, expected, *, match_event=False):
        snapshot = self.live_snapshot(match_event=match_event)
        if snapshot.digest != checked(expected, DIGEST):
            raise Obsolete("PR lifecycle or metadata changed after admission")
        return snapshot

    def open(self):
        self.unique_head()
        _, previous = self.latest(protocol_only=True)
        snapshot = self.live_snapshot(match_event=True)
        receipt = self.receipt(snapshot.digest)
        if previous and previous.generation >= receipt.generation:
            raise Obsolete("A newer or identical attempt already owns the status")
        self.publish("pending", receipt)
        output("snapshot", snapshot.digest)

    def capture(self):
        expected = os.environ.get("EXPECTED_SNAPSHOT", "")
        if self.event == "workflow_dispatch":
            self.unique_head()
            self.require_success(expected)
        snapshot = (self.assert_snapshot(expected) if expected
                    else self.live_snapshot(match_event=True))
        (Path(os.environ["RUNNER_TEMP"]) / "governance-pr.json").write_text(json.dumps(snapshot.pr))
        output("snapshot", snapshot.digest)

    def report(self):
        expected = checked(os.environ["EXPECTED_SNAPSHOT"], DIGEST)
        receipt = self.receipt(expected)
        outcome = os.environ["VALIDATION_OUTCOME"]
        state = {"passed": "success", "rejected": "failure", "infrastructure": "error"}[outcome]
        self.unique_head()
        current, previous = self.latest()
        if not current or previous != receipt or current["state"] != "pending":
            raise Obsolete("This attempt no longer owns the pending status")
        snapshot = self.assert_snapshot(expected)
        if state == "success" and snapshot.pr["draft"]:
            state = "failure"
        self.publish(state, receipt)
        if state != "success":
            raise Blocked(f"Trusted governance status is {state}")

    def require_success(self, expected):
        status, receipt = self.latest()
        if (not receipt or receipt.pr != self.number or receipt.snapshot != checked(expected, DIGEST)
                or status["state"] != "success"):
            raise Blocked("Integration requires the current successful receipt for this PR snapshot")

    def check_rules(self):
        rules = api(f"{self.repo}/rules/branches/main")
        kinds = {rule["type"] for rule in rules}
        required = {"update", "non_fast_forward", "deletion"}
        review = any(
            params["allowed_merge_methods"] == ["merge"]
            and all(params.get(key) is True for key in (
                "require_code_owner_review", "require_review_thread_resolution",
                "dismiss_stale_reviews_on_push", "require_last_push_approval",
            ))
            and params["required_approving_review_count"] >= 1
            for params in (rule["parameters"] for rule in rules if rule["type"] == "pull_request")
        )
        status_check = any(
            params["strict_required_status_checks_policy"]
            and any(check["context"] == CONTEXT and check["integration_id"] == int(self.app_id)
                    for check in params["required_status_checks"])
            for params in (rule["parameters"] for rule in rules if rule["type"] == "required_status_checks")
        )
        if not required <= kinds or not review or not status_check:
            raise Blocked("Required branch protections are not active")

    def merge(self):
        expected = os.environ["EXPECTED_SNAPSHOT"]
        self.check_rules()
        self.unique_head()
        self.require_success(expected)
        snapshot = self.assert_snapshot(expected)
        if snapshot.pr["draft"]:
            raise Blocked("A draft cannot be integrated")
        token = os.environ["MERGE_TOKEN"]
        if not token:
            raise ValueError("Missing merge App token")
        response = api(f"{self.pr_url}/merge", method="PUT", token=token, fields={
            "merge_method": "merge", "sha": self.head, "commit_title": snapshot.pr["title"],
            "commit_message": f"Merge pull request #{self.number}.",
        })
        if response["merged"] is not True:
            raise Blocked("GitHub did not integrate the reviewed head")


def output(name, value):
    with open(os.environ["GITHUB_OUTPUT"], "a") as out:
        print(f"{name}={value}", file=out)


def main(action):
    try:
        job = Governance()
        {"open": job.open, "capture": job.capture, "report": job.report, "merge": job.merge}[action]()
    except Obsolete as exc:
        print(f"Obsolete governance operation: {exc}")
        output("disposition", "obsolete")
        return 1 if action == "merge" or os.environ["GITHUB_EVENT_NAME"] == "workflow_dispatch" else 0
    except Blocked as exc:
        print(exc, file=sys.stderr)
        return 1
    except (ValueError, KeyError, OSError, TypeError, subprocess.CalledProcessError) as exc:
        print(f"Governance infrastructure failure: {exc}", file=sys.stderr)
        return 2
    output("disposition", "current")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1]))
