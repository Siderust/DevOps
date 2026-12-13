# Governance provisioning

The [repository inventory](governance-inventory.md) records organization repository IDs, profiles and enrollment. Discovery includes unmanaged repositories without enrolling them. The Actions manifest identifies the exact audited privileged callers. A repository's own required-check declaration remains authoritative for its CI. Repository-scoped rulesets allow different required checks and release teams across profiles.

## Plan a pilot

1. Merge repository-side adoption through the normal review process. Check the trusted caller, immutable reusable workflow, matching DevOps gitlink, policy and CI checks on `main`. Review CODEOWNERS and obtain consent from the repository maintainers and release team.
2. Install both organization-owned governance Apps on explicitly selected pilot repositories. The status App needs commit statuses write and metadata read. The separate merge App needs contents write, pull requests read and metadata read. Retain the existing keys. Review the installation scope before adding a repository.
3. In the inventory's `provisioning` object, add an entry keyed by the pilot repository name with its reviewed full `audited_main_sha`, existing `review_team` and existing `release_team` slugs. Ensure CODEOWNERS and the review team have enough independent maintainers and that authorized operators can obtain a different person's environment approval. The planner checks for two people on a write-enabled review team and checks required CI names against successful GitHub Actions checks on the audited revision. Review the actual CODEOWNERS patterns and operator coverage independently.
4. Use an organization credential that can read App installations and teams. Use repository Administration read for inventory and plan preflights, and the relevant repository administration permissions for environments, Actions variables and rulesets when applying. Secret creation also needs access to set environment secrets. Use GitHub CLI's secure credential store through an authorized administrative account. A plan uses metadata only.

```bash
python3 scripts/manage-governance.py --discover
python3 scripts/manage-governance.py --check --admin
umask 077
plan=$(mktemp)
python3 scripts/manage-governance.py --repo Siderust/qtty --provision --dry-run > "$plan"
jq . "$plan"
```

Omit `--repo` to plan all pilots. Archive the reviewed plan in the administrative change record. Use `--provision --check` to check provisioning drift with exit 1 for pending operations or blockers. Exit 2 indicates an incomplete or failed read or execution.

## Apply approved provisioning

Run only from a reviewed checkout. Serialize administrative changes while applying. Application recomputes the plan, verifies both private keys against the selected App installations, then creates the missing resources listed in the plan. Provide private key **paths**. The private key files are used locally to sign short-lived App authentication tokens and are passed to GitHub CLI by stdin only for the corresponding environment secret. GitHub secret metadata is used for subsequent checks. Existing keys and variables are preserved. No key is required for discovery, planning or auditing.

```bash
python3 scripts/manage-governance.py --repo Siderust/qtty --apply "$plan" \
  --status-key "$status_key_path" --merge-key "$merge_key_path"
```

New environments are restricted to `main` before any secret can be provisioned. The status environment has no required reviewers. The merge environment requires a team, prevents self-review and requires independently verified disabled admin bypass before secret provisioning. Where GitHub's API omits that field, the planner cannot attest it. An administrator must inspect and disable bypass in the environment UI before any manual secret provisioning. Replan after making changes or after provisioning environments. A subsequent plan can include secrets now that protection exists. For rotation, approve a separate change and replace the specific environment secret using `gh secret set --repo OWNER/REPO --env ENVIRONMENT SECRET < "$new_key_path"`. Verify live operation before revoking the old App key.

## Activate and verify

Provisioning stages new rulesets disabled. It leaves existing rulesets and branch protection in place and reports managed-name conflicts for review. Review the proposed repository merge settings and default Actions permissions in the plan before applying them as part of activation. Apply only the reviewed fields and preserve unrelated settings.

Start with a single pilot. Before enabling the App-bound required status rule, use a separately approved, temporary repository Actions event policy for the exact audited caller and verify that a fresh PR receives the status from the correct App on its exact head. Keep the existing branch protection throughout. Inspect inherited policies. After a successful canary, activate the staged rulesets together with the reviewed repository settings and verify the rules on `main`. Keep the merge credential behind the approved environment. Review and apply the [organization Actions policy](governance-actions.md) once its preflight passes. Verify it works before removing the temporary repository policy by its recorded ID. Perform this separately from provisioning. Confirm the full [governance verification matrix](governance-protection.md), including unauthorized merges, stale SHAs, protected tag operations and fork previews.

## Recover or roll back

If apply stops partway, retain the previous plan and capture a fresh plan. Compare GitHub resource IDs and direct metadata with the original record. Rerun only the missing approved operations with a newly reviewed plan. Before rolling back, check for intervening changes and revoke exposed credentials if needed. Remove only created IDs or resources proven absent in the original plan. Remove a newly created secret by its exact name and environment before removing that environment. Preserve existing legacy protection when disabling staged rules. Follow the [Actions policy rollback](governance-actions.md) for exceptions. A successful read or plan alone is not evidence that governance is active.

For a status-only canary, retain the workflow run URL and the exact PR head SHA
with the App-authored commit status in the change record.
