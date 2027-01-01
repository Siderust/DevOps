# Siderust development governance

This contract applies to repositories that adopt Siderust governance.

## Development and review

Use English for titles, subjects, bodies, and breaking change notes. Reviewers enforce English, substantive descriptions, accurate tests, and whether migration is needed. Automation checks syntax and rejects identifiable placeholders. A checked box is not test evidence.

Commitizen's Conventional Commit schema accepts `build`, `bump`, `chore`, `ci`, `docs`, `feat`, `fix`, `perf`, `refactor`, `revert`, `style`, and `test`, with optional scopes, `!`, and multiline bodies. No message prefix bypass is configured. Add a `BREAKING CHANGE:` footer with the impact when appropriate. Keep individual commits meaningful. An invalid older reachable commit blocks the PR even if the latest message is valid. Fix temporary commits on the feature branch before integration.

Use the organization PR template with its five required headings for Summary, Motivation, Validation, Breaking changes, and Migration. For breaking changes, describe the impact and migration. Mark either section `None.` where applicable. Drafts get preview feedback. Only an open, ready PR can receive a successful trusted status or be merged. [Siderust PR template](https://github.com/Siderust/.github/blob/main/.github/pull_request_template.md)

Install the pinned Commitizen stack from an empty or installer-managed virtualenv and install the shared hooks. Use `scripts/install-commitizen.sh VENV` and `scripts/install-hooks.sh` from DevOps, or their counterparts under `.github/devops` in a consumer. Put the installer's returned bin directory on PATH. The hooks check `commit-msg` and the newly pushed history. A local hook can be skipped, and the server still checks the full PR range. Existing custom hook paths are preserved.

## Releases and integration

Keep generated changelog and declared version fields out of ordinary PRs. Prepare a dedicated `chore(release): …` PR with exactly one Commitizen commit on the current protected base. Keep the tag local until the original commit is reachable from `main`. The trusted validator runs Commitizen and any language integration from the approved parent, compares the full result with the candidate, and normalizes only the generated release heading date. A tagged changelog may retain one leading `## [Unreleased]` heading. The first release below it must still match the approved base version. Project CI checks language-specific semantics separately.

Use **Siderust governance → Run workflow** on `main` to integrate an approved PR. Supply the PR number, exact reviewed head SHA, and the `snapshot=` digest from the current successful trusted status. See the [workflow lifecycle and rollout guide](governance-lifecycle.md). The approved merge App creates a merge commit using the validated title and explicitly fixed message body. The API pins the head and the App respects the separate base ruleset. Governed integration uses merge commits. Keeping the original commits preserves breaking footers, and a release's original tag remains usable. A post-merge audit checks all integrated messages for out-of-band behavior.

## Onboard a repository

1. Choose a reviewed DevOps SHA reachable from protected DevOps `main` and record it at `.github/devops`. Use a small caller for `.github/workflows/governance-shared.yml` at that SHA. Update all reusable workflow references and the gitlink together. DevOps calls its local workflow without a recursive dependency.
2. Keep a local policy JSON describing the changelog path and version fields. Each entry supplies a tracked file and an extended regular expression for its version-bearing lines. Projects with additional manifests or syntax must declare those surfaces and check their semantics in project CI. A project can use Commitizen's configuration-based version without Cargo. Cargo consumers provide their release hooks and a pinned toolchain. An unversioned repository sets `"changelog": null` and `"version_fields": []`. Commit, title, and description checks still apply, and release PRs and release commits are rejected.
3. Use GitHub's inherited organization PR template. A repository that needs its own template must include all five required headings. The validator checks the submitted PR description. Put code owners on workflow files, project CI inputs, policy, Git submodules, permissions, Git hooks, and release scripts.
4. Configure the repository protections in the [activation guide](governance-protection.md). Run the repository's normal CI and the shared tests before enabling the required App status. Keep candidate preview and trusted validation separately named.

If trusted status stays pending after a cancelled attempt, rerun all jobs for the current snapshot. After changes to the head, base or PR details, use the trusted run for the new event. See [recovery by status](governance-lifecycle.md#recover-a-qualifying-pr). A changed head always requires a fresh check and review. For a failed version check, restore the previous values and prepare a dedicated release PR for the version change. For an invalid pin, publish the DevOps commit and wait until it is reachable on protected DevOps `main`.
