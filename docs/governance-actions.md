# Governance Actions policies

Public repositories need an applicable Actions event policy that explicitly allows `pull_request_target` for trusted governance. Keep the GitHub default everywhere else. [GitHub event policies](https://docs.github.com/en/actions/how-tos/administer/control-workflow-execution) apply in addition to actor, dependency, organization and enterprise restrictions.

[The manifest](../governance/actions-policy.json) pairs exact caller workflow paths with the IDs of reviewed repositories. Each path gets its own organization policy, so a repository never inherits an exception for a caller path approved solely for another repository. The event rule allows `pull_request`, `pull_request_target`, `push`, and `workflow_dispatch` at that path. The called workflow uses `workflow_call`; that is an internal invocation, with no separate caller exception. Repository allowlists, workflow dependency controls, rulesets and notification settings are administered independently.

## Security and onboarding

1. Review the default-branch caller and the code it loads before admitting a repository. The trusted caller targets PRs against protected `main` and uses a full-SHA reusable workflow reference across repositories. DevOps uses the local reusable workflow from the caller's revision. Review the canonical base gitlink and URL, the protected paths and the policy used by that revision. Review any caller or gitlink changes under CODEOWNERS.
2. Follow [GitHub protection and activation](governance-protection.md) to install and configure the separate status and merge Apps, their protected environments and least-privilege tokens, and the integration rules. Plan initial provisioning with repository owners so in-flight PRs have a path to receive the required status. Keep App keys scoped to their respective environments, keep fork write tokens disabled and restrict default workflow permissions. Use `scripts/audit-governance.sh Siderust/REPO` to inspect the effective protections. Verify the App identities, secret names and installation coverage, merge-reviewer independence and admin-bypass setting before applying. Secret values are never needed by the policy tool.
3. Add the exact repository name and numeric ID to the manifest for the audited default-branch caller. Inspect repository and inherited Actions policies and Policy insights, including enterprise policies where applicable. Existing policies layer with this one. Resolve any incompatible restrictions through their owners. Use the existing organization and repository Actions permission settings to check whether the approved caller and dependencies can run.
4. Merge the reviewed manifest through normal governance, then run the administration procedure below. Exercise the live verification scenarios before onboarding additional repositories.

The candidate preview executes candidate tooling with read permissions. The trusted validator runs base tooling, fetches PR objects as input, and keeps title and body data out of generated scripts. Status jobs load lifecycle tooling from an approved base checkout and use the status-only App. They never check out the PR head. The manual merge job uses the other App, requires approval and sends the exact validated head to GitHub. Live snapshot checks and strict up-to-date status checks complement the merge rules. See the [lifecycle and rollout guide](governance-lifecycle.md) for snapshot receipts, expected skips and residual API races.

## Check and apply

Run from a reviewed DevOps checkout with Bash, `jq`, and an authenticated GitHub CLI. Use the organization Administration write permission required by the [Actions policies REST API](https://docs.github.com/en/rest/actions/policies) even for policy listing. A classic token or OAuth credential needs `admin:org` and an organization owner. With a fine-grained credential, also grant sufficient repository access to read environment and effective branch-rule settings for the listed targets. Use normal credential storage or injection. Never put tokens on the command line.

```bash
umask 077
plan=$(mktemp)
bash scripts/manage-actions-policy.sh --dry-run > "$plan"
jq . "$plan"
bash scripts/manage-actions-policy.sh --apply "$plan"
bash scripts/manage-actions-policy.sh --check
```

Review the policy inventory, managed pre-change payloads and exact proposed requests in the plan. Save the plan and the returned policy IDs in your restricted change record. `--check` returns 1 for drift on a successful policy read. An API error also fails the command and reports the API error. Apply refuses stale plans and unexpected managed policy shapes. Before writing, it verifies the registered repositories, branch-only environment constraints, merge reviewer requirement and effective App-bound status and update rules. It rereads managed policies after applying. Apply makes no writes when the desired configuration already exists. Serialize administrative changes because GitHub's policy API does not provide an atomic compare-and-swap. A multi-policy apply may stop after one write. Inspect current state and make a fresh plan before retrying.

## Verify and troubleshoot

- Start with a new same-repository PR and a fork PR. Open, reopen, push to, edit, draft and mark ready for review. Verify the trusted run starts on each event and GitHub attributes `siderust/governance` to the configured status App on the exact PR head. Confirm invalid commits, invalid metadata and draft PRs fail closed. Verify the fork preview cannot obtain either App credential.
- Observe the normal push audit on `main`. On an approved test integration, an authorized operator can dispatch governance with the reviewed PR number and exact head. Check that stale SHA, changed metadata, missing approval, an unexpected status source and unauthorized merge attempts remain blocked. Verify normal review and project CI requirements still apply.
- For `startup_failure`, open the run's Annotations and check Policy insights. Confirm the policy applies to the actual caller path and repository, and check inherited event, actor and dependency restrictions. If jobs start but fail, inspect their individual results. Verify the environment restrictions, App installation, App ID variables and secret presence before retrying.
- Run a second dry run and apply after successful verification. All policy entries should show `method: "none"`.

## Rollback

Use the saved plan and policy IDs. For each completed write, fetch the policy with `gh api -H 'X-GitHub-Api-Version: 2026-03-10' "$endpoint"` using the full `orgs/Siderust/actions/policies/ID` endpoint. Compare its write fields with the plan's `after` payload. Resolve concurrent changes with the policy owner before rollback. For an update, restore the prior payload. For a creation, remove exactly the created ID.

```bash
# For an applied PUT, set endpoint to that entry's full endpoint.
jq --arg endpoint "$endpoint" '.policies[] | select(.endpoint == $endpoint and .method == "PUT") | .before' "$plan" |
  gh api -H 'X-GitHub-Api-Version: 2026-03-10' --method PUT "$endpoint" --input -

# For an applied POST, set endpoint to the full endpoint using the returned ID.
gh api -H 'X-GitHub-Api-Version: 2026-03-10' --method DELETE "$endpoint"
```

Read each restored policy or confirm deletion, rerun the policy inventory and check Policy insights. Keep branch and environment protections active during recovery. If a rollback restores the default event block, trusted status publication waits until an audited exception is restored.
