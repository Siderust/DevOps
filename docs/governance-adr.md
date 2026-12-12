# ADR 1 — Protect the integration path independently of PR code

## Audit

The first milestone covers the public DevOps and Qtty repositories on Siderust's GitHub Free organization. At audit time DevOps had no main protection, Qtty had no required checks or approving reviews, both allowed all three merge methods, neither had an active tag ruleset or deployment environment, and neither required an organization workflow. The existing title check ran from the candidate PR. Release rehearsal ran candidate configuration and was suitable for read-only feedback. Qtty's CI granted write permissions to build jobs that needed none. Qtty #60 contains the pre-adoption invalid commit `482521acfa4c825be6545440b054de9736d5729b`.

## Decision

Use a read-only candidate preview and a separate trusted-base workflow. A pinned reusable workflow keeps entry points small. The trusted path fetches Git objects, reads live PR metadata, and runs an independently pinned policy against the approved base. For Qtty it checks the base gitlink before loading shared tooling. It never checks out or executes the candidate. A dedicated GitHub App supplies the required commit status identity. Its token is restricted to that repository and status updates, and is passed only to reporting steps. Normal GitHub Actions checks cannot supply that App identity.

Use merge commits for all governed PRs. This preserves significant commits and breaking footers, and preserves Commitizen's prepared release commit. The protected integration path uses a separately scoped App token and supplies the validated PR title explicitly to the merge API, with the exact head SHA. Require this App as the sole updater in a separate ruleset so the App's update bypass does not bypass reviews, checks or other protections. Restrict its availability to an authorized operator. A read-only post-merge audit detects out-of-band changes and is evidence, not a blocking rule.

Protect release fields with trusted-base configuration and compare releases against Commitizen replay from the approved parent. Validate language-specific syntax and runtime behavior in the normal project CI. A riskier design would run candidate Cargo hooks or candidate Actions with the status or publication token. GitHub required organization workflows and native commit metadata matching are not relied upon for the Free milestone. Binding a required check to the GitHub Actions App alone permits other workflows from the same App to supply a matching check name.

## Boundaries

Branch and tag rules, App installations, environment restrictions and code ownership need separate activation after the bootstrap PRs. Preview runs are deliberately distinct from the blocking App status. GitHub does not offer a conditional merge on PR metadata or base SHA. Strict up-to-date checks and a live metadata reread immediately before merge limit this window. A title edit cannot change the validated title explicitly sent to the merge API. A description-only edit may still race the API call. GitHub administrators with ruleset-editing authority can change the controls. Control that authority through organization membership and audit logs.

A preview can initialize the canonical changelog preamble and previously absent version files on a base with neither an adopted policy nor Commitizen configuration. Trusted validation has no bootstrap switch.

The initial Qtty PR predates the policy. To bootstrap without rewriting its review branch or putting the known invalid commit on main, use a one-time approved squash of Qtty #60 with its validated Conventional Commit title after DevOps #1 lands preserving the DevOps pin. Activate merge-only protection after that bootstrap. The validator has no legacy-commit bypass.
