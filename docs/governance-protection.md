# GitHub protection and activation

The [ADR](governance-adr.md) explains the trust boundary. This baseline uses [repository rulesets](https://docs.github.com/en/repositories/configuring-branches-and-merges-in-your-repository/managing-rulesets/available-rules-for-rulesets) and dedicated App identities.

## Provision and verify

Use the [Actions policy procedure](governance-actions.md) to activate the trusted event after provisioning the Apps and protections below.

1. Assign a visible, write-enabled maintainer team to the protected CODEOWNERS paths. Include independent reviewers so authors can obtain the required approvals.
2. Land the approved shared tooling revision using a merge commit that preserves its SHA. Ensure the consumer pin is reachable from a durable remote ref before adoption. Review any repository-specific bootstrap exception as part of the rollout.
3. Register two dedicated GitHub Apps installed only on the repositories they govern. The status App needs commit statuses write and metadata read. The separate merger needs contents write, pull requests read and metadata read. Keep key material out of repository and organization-wide secrets.
4. Create `governance-status` and `governance-merge` environments in each governed repository. Allow only the `main` branch to deploy and reject all tag and PR refs. Store `GOVERNANCE_STATUS_APP_KEY` and `GOVERNANCE_MERGE_APP_KEY` in their corresponding environments. Set the non-secret repository variables `GOVERNANCE_STATUS_APP_ID`, `GOVERNANCE_STATUS_BOT_ID` and `GOVERNANCE_MERGE_APP_ID`. Verify the status bot account ID against the configured status App’s slug and the author of an observed status. The bot account ID and App registration ID are distinct. Require independent reviewers, prevent self-review and disable admin bypass for merger approvals. The automated status environment uses protected-ref restrictions so normal status reporting needs no human approval. Set default Actions permissions to read and keep fork write tokens disabled.
5. Produce and review the repository settings and separate active rulesets using `bash scripts/render-rulesets.sh CHECKS_JSON STATUS_APP_ID ACTIONS_APP_ID MERGE_APP_ID RELEASE_TEAM_ID`. Use the consumer's listed required checks. Read the GitHub Actions App ID from a successful project check run. Apply repository settings and import each ruleset through the repository API or UI after verifying the exact targets and actors. The normal branch ruleset has no bypass. The separate update-only ruleset grants the merge App a pull-request-only bypass. The tag creation ruleset grants the release team a narrow bypass. Tag updates and deletions remain in their own no-bypass ruleset.
6. Verify effective settings using `bash scripts/audit-governance.sh OWNER/REPOSITORY` and inspect the active ruleset details for actor scopes. Confirm a fresh normal PR receives `siderust/governance` from the status App. Check that missing and spoofed statuses, human merge attempts, force pushes, tag updates and project check failures are blocked before prescribing the workflow for contributors. Preserve CI and review gates when migrating existing branch protection. Give publishing its own protected environment and scoped registry token.

Do not expose a status or merge App key to the candidate workflow. The approved-base validation job has only read permissions and no App token. It reads candidate Git objects and API metadata, then checks the input snapshot against a fresh API read. The status and merge jobs never run candidate code. The merge path requires a successful status receipt from the configured bot for the exact reviewed PR snapshot, validates it from base tooling, checks effective integration rules, and rereads the snapshot immediately before submitting the validated title and exact head. GitHub’s merge API has an atomic head condition. See the [remaining concurrency limits](governance-lifecycle.md#remaining-concurrency-limits). Scope App installation, keep status and merge keys separate, and restrict administrator membership to limit policy-edit bypass.

## Enforcement matrix

| Requirement | Mechanism and location | Verification | Blocking after activation |
| --- | --- | --- | --- |
| New commits, title and temporary messages | Shared Commitizen config and trusted `check-commits.sh` | Valid, invalid, mixed range, merge and history fixtures | Yes, trusted App status and merger |
| English, meaningful evidence and migration relevance | CODEOWNERS and independent review, plus PR headings and placeholder checks | GitHub reviews and description fixtures | Review is required. Quality and English need human judgment |
| Current PR state | Edit and sync triggers, snapshot digest and live reread in shared workflow | Stale title, body, draft, base and head tests | Yes at validation and before merge. A description edit can race the final API call |
| Policy and reusable tooling | Approved base and immutable reusable workflow, App-bound status, code ownership and pin checks | Candidate config and invalid gitlink fixtures, pinned references | Yes once App identity and ownership are active |
| Generated changelog and version | Shared projection and trusted-base Commitizen replay | Unauthorized edits, valid and tampered prepared release fixtures | Yes for declared version fields and full release replay |
| Preservation of integration history | Merge-only GitHub rules plus sole merge App and post-merge audit | Ruleset render tests and repository audit | Yes through the merge actor. Post-merge audit is observational |
| Project tests and reviewer gates | Strict required CI, owner review, recent-push approval and conversation resolution | GitHub rules audit and CI runs | Yes after provisioning. Governance uses its own status identity |
| Tag and publication integrity | No-bypass immutable tags, restricted tag creation and protected publication | Ruleset audit and unauthorized publication fixtures | Yes after tag and environment provisioning |
| Local hook checks | Shared Git hooks | Local validation and push range implementation | Advisory. Remotely enforced policy is authoritative |

Use effective settings and attempted operations to confirm enforcement. See the [security guidance for trusted PR events](https://docs.github.com/en/actions/reference/security/securely-using-pull_request_target).

Map both App secret names explicitly in the reusable workflow caller. Guard the status mapping with `pull_request_target` and the merge mapping with `workflow_dispatch` on `main`, as in the DevOps caller. Store the keys only in their respective job environments. GitHub resolves environment secrets in the called jobs when the caller passes their names.
