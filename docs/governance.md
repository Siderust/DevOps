# Siderust development governance

This contract applies first to DevOps and Qtty. Reuse the same policy for future consumers.

## Development and review

Use English for titles, subjects, bodies, and breaking change notes. Reviewers enforce English, substantive descriptions, accurate tests, and whether migration is needed. Automation checks syntax and rejects identifiable placeholders. A checked box is not test evidence.

Commitizen's Conventional Commit schema accepts `build`, `bump`, `chore`, `ci`, `docs`, `feat`, `fix`, `perf`, `refactor`, `revert`, `style`, and `test`, with optional scopes, `!`, and multiline bodies. No message prefix bypass is configured. Add a `BREAKING CHANGE:` footer with the impact when appropriate. Keep individual commits meaningful. An invalid older reachable commit blocks the PR even if the latest message is valid. Fix temporary commits on the feature branch before integration.

Use the five required headings in the [PR template](../.github/pull_request_template.md). For breaking changes, describe the impact and migration. Mark either section `None.` where applicable. Drafts get preview feedback. Only an open, ready PR can receive a successful trusted status or be merged.

Install the pinned Commitizen stack from an empty or installer-managed virtualenv and install the shared hooks. Use `scripts/install-commitizen.sh VENV` and `scripts/install-hooks.sh` from DevOps, or their counterparts under `.github/devops` in a consumer. Put the installer's returned bin directory on PATH. The hooks check `commit-msg` and the newly pushed history. A local hook can be skipped, and the server still checks the full PR range. Existing custom hook paths are preserved.

## Releases and integration

Keep generated changelog and declared version fields out of ordinary PRs. Prepare a dedicated `chore(release): …` PR with exactly one Commitizen commit on the current protected base. Keep the tag local until the original commit is reachable from `main`. The trusted validator runs Commitizen and any language integration from the approved parent, compares the full result with the candidate, and normalizes only the generated release heading date. Project CI checks language-specific semantics separately.

Use **Siderust governance → Run workflow** on `main` to integrate an approved PR. Supply the PR number and the exact reviewed head SHA. The approved merge App creates a merge commit using the validated title and explicitly fixed message body. The API pins the head and the App respects the separate base ruleset. Squash and rebase are disabled after the bootstrap. Keeping the original commits preserves breaking footers, and a release's original tag remains usable. A post-merge audit checks all integrated messages for out-of-band behavior.

## Onboard a repository

1. Choose a reviewed DevOps SHA reachable from protected DevOps `main` and record it at `.github/devops`. Use a small caller for `.github/workflows/governance-shared.yml` at that SHA. Update the caller and gitlink together. DevOps calls its local workflow without a recursive dependency.
2. Keep a local policy JSON describing the changelog path and version fields. Each entry supplies a tracked file and an extended regular expression for its version-bearing lines. Projects with additional manifests or syntax must declare those surfaces and check their semantics in project CI. A project can use Commitizen's configuration-based version without Cargo. Qtty provides the Cargo integration through existing hooks and a pinned toolchain input.
3. Materialize the canonical PR template from the pinned DevOps revision into `.github/pull_request_template.md`. This is the location GitHub reads automatically. The submodule check verifies these exact bytes and checks that the reusable workflow reference agrees with the gitlink. Put code owners on workflow files, project CI inputs, policy, Git submodules, permissions, Git hooks, and release scripts.
4. Configure the repository protections in the [activation guide](governance-protection.md). Run the repository's normal CI and the shared tests before enabling the required App status. Keep candidate preview and trusted validation separately named.

If trusted status is pending after editing a PR or advancing the base, update the branch from `main` and retry the trusted run. A changed head always requires a fresh check and review. For a failed version check, restore the previous values and prepare a dedicated release PR for the version change. For an invalid pin, publish the DevOps commit and wait until it is reachable on protected DevOps `main`.
