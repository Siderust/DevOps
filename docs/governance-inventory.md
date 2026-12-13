# Organization governance inventory

The [repository inventory](../governance/repositories.json) records stable repository identities and profiles. A candidate is discovered but not authorized for privileged workflows. A pilot is listed in the existing Actions policy manifest; this records desired admission, not live enforcement. Excluded repositories require a deliberate enrollment decision. The two manifests have distinct responsibilities, and the audit rejects inconsistent identities or pilot entries.

Use Python 3 and an authenticated GitHub CLI from DevOps:

```bash
python3 scripts/manage-governance.py --discover
python3 scripts/manage-governance.py --check
python3 scripts/manage-governance.py --dry-run --repo Siderust/qtty
python3 scripts/manage-governance.py --check --repo Siderust/qtty --admin
```

Discovery enumerates organization repositories and reports renamed, missing, archived and unmanaged identities without changing GitHub. Check pins repository inspection to the current main SHA. It inspects governance caller presence, declared checks, CODEOWNERS presence and canonical DevOps pin consistency. The optional administrative audit reads environment, secret-name, App ID variable and branch-rule metadata. It does not retrieve secret values. Check exits with 2 for detected blockers or incomplete inspection. Administrative mode also exits with 2 until full enforcement verification is implemented; it cannot be used as an activation gate. Dry-run is an informational readiness report, **not an executable administrative plan**.

Static detection does not prove that a YAML workflow is safe or that required CI names match successful check runs. Administrative checks are partial and do not establish App installation, App permissions, reviewer independence, inherited policies, or enforcement. The tool never declares a repository active. An administrator must review those properties and exercise real workflows. Follow [protection and activation](governance-protection.md) and [Actions policy administration](governance-actions.md) for existing administrative tools.

## Enrollment and rollout

Start with DevOps, qtty and affn. Review the default-branch caller, project checks, independent reviewer coverage, and App permissions. Prepare consumer PRs for missing files before changing protected branch rules. Review additional core crates and data repositories next, then bindings and documentation or infrastructure repositories. The profile classifies the repository, not its required checks; required checks remain declared by the consumer. Repositories without a shared caller must adopt one before policy admission. A new repository is reported as unmanaged until its stable ID and profile are reviewed.

Do not set a required status or a controlled merge rule before a viable bootstrap path and independent reviewers have been established. The existing policy script requires protected integration rules; reconcile this dependency with the administrator in a reviewed activation plan before attempting live writes. Do not circumvent the preflight or disable existing protections.

Private App keys are not inputs to this audit. Provision them only from an authorized local administrator session into protected environment secrets, following the activation guide. Do not use keys shared in chat or committed to any repository. Rotate exposed keys through GitHub App settings.

## Scope of verification

Offline inventory and readiness fixtures run in DevOps CI. This entry point does not yet provision teams, environments, rulesets or secret values, and does not apply policies. Existing administrative tooling remains authoritative for applying reviewed Actions policies. Live administrative reconciliation and activation require a separate reviewed implementation and verified owner credentials.
