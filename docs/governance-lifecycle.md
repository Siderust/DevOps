# Governance lifecycle and consumer rollout

## Events and outcomes

| Trigger | Work performed | Expected skips |
| --- | --- | --- |
| `pull_request` | Read-only preview of the candidate. A superseded or closed PR ends the preview early. | Trusted status and integration jobs, plus the push audit. |
| `pull_request_target` on `main` | Claim a pending status for the current open PR, run approved-base validation, and publish the result while the attempt still owns that snapshot. | Integration and push audit. Validation and reporting also skip when admission finds an obsolete event. |
| `workflow_dispatch` on `main` | Validate the operator-supplied PR number, head and snapshot against the trusted receipt and live PR. After independent environment approval, the merge App rechecks the gate and requests integration. | Opening and reporting statuses, plus the push audit. The merge job skips if validation fails. |
| `push` on `main` | Audit commit messages introduced by this push. | Preview, status and integration jobs. |

The trusted status uses the existing `siderust/governance` context. It records
`v2 pr=<number> run=<run number>.<attempt> snapshot=<digest>` and links to the
attempt. A digest covers the PR number, open/draft state, title, body, target
ref and SHA, head SHA and latest relevant lifecycle event. Admission compares
the webhook snapshot with the live PR. Reporting requires ownership of the
latest trusted pending receipt and rereads the lifecycle and PR metadata
before writing. Closing and reopening with the same head changes the
lifecycle even if the description and title stay the same.

Current policy rejections report `failure`. Unexpected tooling, Git or API
failures report `error` when the trusted publisher can still verify ownership
and write. A failure to read or post leaves the existing status in place and
fails the workflow. A cancelled job publishes no terminal status. Obsolete
validation and reporting succeed as no-ops, tagged with the obsolete
disposition in their logs. An obsolete integration request fails. An old
rerun cannot replace a trusted receipt from a newer run. Re-running all jobs
can claim a new attempt on the same event while that event remains current.
Re-running only failed jobs can reuse an earlier pending job, so it cannot
complete that earlier attempt.

All trusted publication and integration jobs use one repository-wide
concurrency group with queued runs and no in-progress cancellation. Separate
preview and audit groups let pushes be audited while the gate is active.
Run order can still differ from webhook order. The per-caller run number and
attempt, checked against the trusted status history, decide whether a writer
can claim a snapshot. Keep one registered governance caller per repository
and retain its workflow path during upgrades.

A status belongs to a repository and head SHA. If more than one open PR
targets `main` at that SHA, those PRs cannot claim the context or integrate.
The gate also checks uniqueness at report and merge time. When a single PR
remains, run trusted governance again on its current snapshot.

## Recover a qualifying PR

- For a cancelled run or a transient tool failure, rerun all jobs for the
  latest trusted event. If the event is stale, use the run for the current
  head, target and metadata. After advancing `main`, updating the PR branch
  emits a new event. A real metadata edit can also trigger a new validation
  when GitHub's strict up-to-date rule already permits the head.
- For a failed policy check, correct the inputs that the validation identified.
  For an API or permission error, check the status environment, repository
  App installation, bot identity and caller token permissions before retrying.
- Before dispatching, take the snapshot digest from the current successful
  trusted status on the reviewed head. Pass it as `merge_snapshot` with
  `merge_pr` and `merge_head` in the protected caller. A changed snapshot or a
  pending, legacy, missing or wrong-PR status requires a fresh trusted result
  and a new dispatch.

## Remaining concurrency limits

The Actions lock orders executions of the migrated trusted caller. GitHub PR
edits, closes, head updates and external callers do not acquire that lock.
GitHub has no compare-and-set between reading a PR and posting its commit
status. A PR can change after the final read or while a write is in flight.
A status can therefore briefly describe the last observed snapshot. The
protected merge path treats it as a receipt for that exact snapshot, validates
again and compares live state before merging. Statuses alone do not authorize
a merge, including when another PR shows the same commit status in the UI.

The merge REST API atomically verifies the supplied head SHA. The base ref,
base SHA, lifecycle, title and description are checked immediately before the
call. GitHub does not expose a matching atomic metadata or base argument.
Strict up-to-date, review and App-bound status rules remain active at the
server. The merge request supplies the validated title and fixed body. An
edit or retarget concurrent with the merge request remains a platform
limitation. The post-merge audit checks resulting commit messages.

A pending environment approval occupies the trusted group. Review or cancel
unneeded dispatches promptly. GitHub's queue is bounded, and older reusable
workflow revisions, direct administrators and other workflows do not acquire
the same lock. Drain old executions during migration and restrict updates to
the merge App through the separate update-only ruleset. There is no
enforcement guarantee on a repository with inactive rules or an unrelated
bypass.

## Upgrade a pinned caller

1. Merge and review the DevOps revision. Record its full reachable SHA.
   Keep the existing context and its App-bound rule. Use one consumer PR to
   update the canonical DevOps gitlink, governance caller and other reusable
   references sharing that pin. The DevOps repository updates its local
   caller in the same commit as the reusable workflow.
2. Before activation, verify both App installations and permissions, the
   status bot user ID, code owners, protected environments and effective
   rulesets using the [activation guide](governance-protection.md). Set
   `GOVERNANCE_STATUS_BOT_ID` to the numeric bot account ID, distinct from
   `GOVERNANCE_STATUS_APP_ID`. The two Apps only need their existing grants.
3. Match [the local caller](../.github/workflows/governance.yml) for
   `statuses: read`, `merge_snapshot` and `merge-snapshot`. Keep the existing
   read-only token defaults, immutable references, event mappings and
   environment secrets. Use the same caller path. Pause integration and
   drain queued and active runs using the previous pin before landing the
   consumer upgrade. Do not rerun historic callers after the cutover.
4. Trigger a fresh trusted validation for every in-flight PR that will
   integrate under the new caller. In a protected canary, verify a genuine
   policy failure, a same-SHA metadata edit, a close during validation, a
   reopen, a full rerun, rejection of a stale dispatch, and a reviewed
   integration with its subsequent push audit. Verify that independent
   approvals and required CI remain effective. Resume normal integration
   after the canary and review the remaining repositories in batches.
5. If cutover stalls, leave the protected checks active and stop dispatches.
   Diagnose using the status receipt and workflow attempt. A rollback is a
   reviewed repin with a drained queue and fresh trusted status for every
   affected head.
