# Siderust DevOps

Shared release tooling for Siderust repositories. Commitizen owns release versions, changelog generation, commits, and tags. Cargo owns dependency resolution, packaging, and publish order. Each consumer owns its version declarations, release branch, crate selection, fixture paths, and approval policy.

## Prerequisites

Use Git with full history and tags, Bash on Linux with GNU coreutils and sed, Python 3.12 with `venv`, jq, and Cargo 1.90 or later for workspace publication. Use the same exact Cargo version locally and in release CI so a lockfile generated locally can be replayed. The integration tests use Cargo 1.99.0. This release toolchain is independent of the crates' supported compiler versions.

Install the pinned Commitizen stack from the shared checkout. For a consumer, run from its root.

```sh
bin=$(bash .github/devops/scripts/install-commitizen.sh "${XDG_CACHE_HOME:-$HOME/.cache}/siderust/commitizen")
export PATH="$bin:$PATH"
```

## Consumer interface

Run scripts from anywhere inside the consumer checkout, using the appropriate path to the script. Paths passed to release scripts are relative to the consumer's Git root.

| Entry point | Contract |
| --- | --- |
| `scripts/install-commitizen.sh VENV` | Installs the locked Python packages into a dedicated environment. Prints the absolute bin path to stdout. |
| `actions/setup-commitizen` | Installs the same packages under a pinned Python runtime and exposes `cz` to subsequent steps. Takes no inputs. |
| `scripts/check-pr-title.sh TITLE` | Checks one title with the consumer's Commitizen configuration. Pass the title as a quoted argument. |
| `scripts/sync-cargo-lockfiles.sh [FIXTURE_MANIFEST ...]` | Commitizen pre-bump hook. Runs `cargo update --workspace` for the root and each explicitly named independent fixture with a tracked lockfile. Stages the root Cargo manifest and affected lockfiles. Commitizen stages the configured version files. |
| `scripts/check-release.sh BASE HEAD CHANGELOG [FIXTURE_MANIFEST ...]` | Checks an ordinary or prepared release PR. Both refs must resolve locally. On first adoption, the proposed `.cz.toml` supplies the Cargo version provider for reading the base tree. Accepts a repository-relative Markdown changelog and the same fixture manifests as the hook. Initializes pinned submodules in a disposable checkout, with a synthetic fix commit for ordinary PRs. For a prepared release PR it regenerates the proposed tip from its parent and compares the release tree, commit message, and changelog. It checks historical release text, original tag refs, and locked Cargo metadata. |
| `scripts/publish-cargo.sh TAG RELEASE_BRANCH_REF [--check\|--dry-run] [--exclude PACKAGE] [--package PACKAGE]` | Requires a clean checkout at the exact tag, reachability from the supplied authorized local or remote-tracking branch ref, and matching configured release and crate versions. Selects workspace crates eligible for crates.io by default. Repeat `--exclude` to omit manual targets or repeat `--package` to select an explicit set. `--check` validates without packaging. `--dry-run` invokes Cargo with verification and no upload. With neither flag, Cargo publishes. |
| `templates/commitizen-changelog.j2` | Shared Markdown template with bracketed versions and UTC release dates. Use it with Commitizen's incremental changelog mode. |

Exit status 0 indicates success, including an empty publication selection. Status 2 indicates invalid script arguments. Other nonzero statuses indicate validation or tool failures, with Commitizen and Cargo diagnostics preserved. The publisher expects one shared release version among selected packages and supports single crates and workspaces, including registry-versioned internal path dependencies. For independently versioned members, opt in only the packages aligned with the authoritative release version.

## Adopt in another repository

1. Add the public submodule and check out an approved DevOps commit. Commit the gitlink and `.gitmodules` together.

   ```sh
   git submodule add https://github.com/Siderust/DevOps.git .github/devops
   git -C .github/devops checkout --detach APPROVED_COMMIT
   git add .gitmodules .github/devops
   ```

2. Set up repository-local Commitizen configuration. The following example assumes a Cargo version, a tracked lockfile, a dated Markdown changelog, and tags such as `v1.2.3`.

   ```toml
   [tool.commitizen]
   name = "cz_conventional_commits"
   allowed_prefixes = []
   version_provider = "cargo"
   version_scheme = "semver2"
   tag_format = "v$version"
   legacy_tag_formats = ["$version"]
   update_changelog_on_bump = true
   changelog_incremental = true
   changelog_file = "CHANGELOG.md"
   template = ".github/devops/templates/commitizen-changelog.j2"
   pre_bump_hooks = ["bash .github/devops/scripts/sync-cargo-lockfiles.sh"]
   bump_message = "chore(release): $current_version → $new_version"
   ```

   The bare version format lets Commitizen recognize headings such as `## [1.2.3] - 2026-01-02`. Keep the prior release entry and tag in place before enabling rehearsal. Add anchored Commitizen `version_files` entries for workspace-inherited internal dependency requirements and other release-version declarations. List any independent fixture manifest whose lockfile is tracked in both the hook and rehearsal invocation. Test the first adoption in a disposable checkout.

3. Keep workflow entry points under the consumer's `.github/workflows/`. Use Ubuntu 24.04 for the pinned Python build. Check out the PR head with `submodules: recursive`, `persist-credentials: false`, and `fetch-depth: 0` for tag or history checks. Call `./.github/devops/actions/setup-commitizen`. Use a read-only `pull_request` workflow for title and release checks, and pass the event title and base/head SHAs through environment variables. Invoke the shared scripts with shell quoting. Retain the consumer's existing checks, feature matrix, and trigger policy.

4. In a separate publication workflow, allow only the approved tag pattern. Before running publication tooling, compare the actual checkout with the authorized release branch from the remote. Run `--dry-run` without registry credentials, then expose the registry secret only to the upload step. Put the upload job in a GitHub environment where required reviewers or deployment restrictions apply. Keep manually approved crates outside the automatic selection with `--exclude`. If a manual path is needed, require explicit selection and any consumer-specific safety checks.

## Local development and releases

Use `cz commit` or author English Conventional Commits directly. Initialize existing checkouts with `git submodule sync --recursive` followed by `git submodule update --init --recursive`. Fresh clones can use `git clone --recurse-submodules URL`.

For a release, fetch the authorized branch and tags, start with a clean branch based on its tip, and set `TZ=UTC`. Run `cz bump --dry-run --check-consistency` followed by `cz bump --yes --check-consistency`. Commitizen prepares the bump and tags it locally. Keep the release commit at the tip of the release PR and keep its new tag local. CI replays the bump on its parent using the visible history and compares the resulting changes. It substitutes the original commit's UTC date in the replayed heading before comparing bytes, so later runs can validate the original changelog.

Before proposing the release, use the shared publisher with `--dry-run`. Its branch argument must include the tagged commit, so use the local release-preparation branch for this check only. CI must use the authorized remote-tracking release branch to publish. After the approved PR is merged with the original release commit intact, verify reachability from the freshly fetched authorized branch before pushing the release tag. Keep all existing tags immutable.

## Updating the pin

Fetch in `.github/devops`, inspect the DevOps changes and checkout the exact reviewed SHA or release tag, then stage the gitlink. Confirm the commit is reachable from a durable remote ref before pushing the consumer change. Review the pin update like any other code change and run the consumer's release rehearsal and CI. A normal submodule update checks out the recorded SHA. The `--remote` option is for deliberate upgrades and belongs outside CI.

DevOps follows Semantic Versioning. While the tooling is at 0.x, review minor upgrades for interface changes. Preserve working versions until each consumer has had a chance to adopt the upgrade. The DevOps repository is independently testable with `bash tests/release.sh`.

## Security and troubleshooting

Protect authorized release branches with PR reviews and protect version tag creation and updates with repository rules. PR workflows run without publication credentials, including forks. Pin any external Actions used by new release workflows to reviewed commit SHAs. Treat a gitlink change as an executable dependency update. Only reviewed commits on the authorized branch may receive credentials. Grant registry tokens only the package scopes they need. The rehearsal clone removes its source remote and keeps generated commits and tags local.

- A missing action path usually indicates an uninitialized submodule. Synchronize and initialize it, then check the recorded SHA.
- A missing release tag or branch ref usually indicates a shallow checkout or stale refs. Fetch complete history, the current authorized branch, and tags.
- An unexpected bump or changelog diff usually indicates changed history, a moved base, a different toolchain, or a release commit made outside UTC. Update the preparation branch and regenerate using the pinned tools. Prior entries should be recognized by Commitizen's configured tag formats.
- If Cargo reports an unlocked fixture, check that its manifest is listed in the hook and rehearsal. Resolve any intentional dependency changes in their own reviewed commit before preparing a release.
- If Cargo reports a package already exists, confirm the prior upload in crates.io before retrying. Pass an explicit set of still-unpublished packages when recovering from a partial upload. A registry can limit how many new package versions are accepted in a short period.
