# ADR 1 — Protect the integration path independently of PR code

## Context

Changes to a pull request can include changes to the workflows and policy used to validate it. Integration needs a trusted policy source, a status identity under separate control, and a merge path that preserves the commits used to calculate releases.

## Decision

Use a read-only candidate preview and a separate trusted-base workflow. A pinned reusable workflow keeps entry points small. The trusted path fetches Git objects, reads live PR metadata, and runs policy from the approved base without checking out or executing the candidate. It verifies a consumer's base gitlink before loading shared tooling. A dedicated GitHub App supplies the required commit status identity. Its status receipt binds the result to the PR number, snapshot and Actions attempt. Trusted publication and integration share a repository-wide lock. Candidate preview and the push audit run independently. Its token is restricted to that repository and status updates, and is passed only to reporting steps.

Use merge commits for all governed PRs. This preserves significant commits and breaking footers, and preserves Commitizen's prepared release commit. The protected integration path uses a separately scoped App token and supplies the validated PR title explicitly to the merge API, with the exact head SHA. Require this App as the sole updater in a separate ruleset so the App's update bypass does not bypass reviews, checks or other protections. Restrict its availability to an authorized operator. A read-only post-merge audit detects out-of-band changes and is evidence, not a blocking rule.

Protect release fields with trusted-base configuration and compare releases against Commitizen replay from the approved parent. Validate language-specific syntax and runtime behavior in project CI. Binding a required check to the GitHub Actions App alone permits other workflows from the same App to supply a matching check name. The dedicated status identity keeps governance independent of that shared check source.

Share Cargo release authorization and publication through a reusable workflow. Consumers retain their triggers and package allowlists. Verification runs without registry credentials on a separate runner from the protected upload job. Both jobs use the tooling recorded at the authorized release commit so that recovery reproduces the original release checkout.

Use exact caller paths and repository IDs in the organization Actions event policy. GitHub retains its default public-repository event restriction outside those paths. Review the base caller, policy pin and protected environments before granting an exception. See [policy administration](governance-actions.md).

Provision administrative resources from the reviewed organization inventory. Stage new branch and tag rules disabled, exercise a trusted status canary while existing protections remain in force, then activate the reviewed restrictions. See [governance provisioning](governance-provisioning.md).

## Boundaries

Blocking enforcement depends on effective branch and tag rules, App installations, environment restrictions, and code ownership. Preview runs provide feedback. Strict up-to-date checks, an exact successful receipt, fresh validation and a final live reread limit stale integration. The merge API receives the validated title and head SHA. GitHub commit statuses and PR metadata do not share an atomic update operation. See the [lifecycle constraints](governance-lifecycle.md#remaining-concurrency-limits). Restrict ruleset-editing authority through organization membership and audit logs.

A preview can initialize the canonical changelog preamble and previously absent version files on a base with neither an adopted policy nor Commitizen configuration. Trusted validation has no bootstrap switch.

The commit validator applies the same rules to every commit introduced by a PR.
