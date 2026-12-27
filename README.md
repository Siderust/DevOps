# Siderust DevOps

Shared release tooling for Siderust repositories. Commitizen owns release versions, changelog generation, commits, and tags. Cargo owns dependency resolution, packaging, and publish order. Each consumer owns its version declarations, release branch, crate selection, fixture paths, and approval policy.

See [Portable Rust checks](docs/portable-rust.md) for running host consumers and linking bare-metal binaries with the shared composite action.

## Prerequisites

Use Git with full history and tags, Bash on Linux with GNU coreutils and sed, CPython 3.12 with `venv` on glibc Linux x86-64 or arm64, jq, and Cargo 1.90 or later for workspace publication. Use the same exact Cargo version locally and in release CI so a lockfile generated locally can be replayed. The integration tests use Cargo 1.99.0. This release toolchain is independent of the crates' supported compiler versions.

Install the pinned Commitizen stack from the shared checkout. For a consumer, run from its root.

```sh
bin=$(bash .github/devops/scripts/install-commitizen.sh "${XDG_CACHE_HOME:-$HOME/.cache}/siderust/commitizen-venv")
export PATH="$bin:$PATH"
```

## Consumer interface

Run scripts from anywhere inside the consumer checkout, using the appropriate path to the script. Paths passed to release scripts are relative to the consumer's Git root.

| Entry point | Contract |
| --- | --- |
| `scripts/install-commitizen.sh VENV` | Builds a clean virtual environment from hashed wheels and runs `pip check`. Use an empty directory or one previously created by this installer. Prints its absolute bin path to stdout. |
| `actions/setup-commitizen` | Installs the same packages under a pinned Python runtime and exposes `cz` to subsequent steps. Takes no inputs. |
| `scripts/check-pr-title.sh TITLE` | Checks one title with the consumer's Commitizen configuration. Pass the title as a quoted argument. |
| `scripts/sync-cargo-lockfiles.sh [FIXTURE_MANIFEST ...]` | Commitizen pre-bump hook. Runs `cargo update --workspace` for the root and each explicitly named independent fixture with a tracked lockfile. Stages the root Cargo manifest and affected lockfiles. Commitizen stages the configured version files. |
| `scripts/check-release.sh BASE HEAD CHANGELOG [FIXTURE_MANIFEST ...]` | Checks first adoption, ordinary PRs and prepared releases, including the first release. Both refs must resolve locally. On first adoption, the proposed `.cz.toml` supplies the Cargo version provider for reading the base tree. Accepts a repository-relative Markdown changelog and the same fixture manifests as the hook. Initializes pinned submodules in a disposable checkout, with a synthetic fix commit for ordinary PRs. For a prepared release PR it regenerates the proposed tip from its parent and compares the release tree, commit message, and changelog. It checks historical release text, original tag refs, and locked Cargo metadata. |
| `scripts/publish-cargo.sh TAG RELEASE_BRANCH_REF [--check\|--dry-run] [--exclude PACKAGE] [--package PACKAGE]` | Requires a clean checkout at the exact tag, reachability from the supplied authorized local or remote-tracking branch ref, and matching configured release and crate versions. Selects workspace crates eligible for crates.io by default. Use repeated `--exclude` options or repeated `--package` options. All names must exist in the workspace and each may appear once. An empty selection fails. `--check` validates without packaging. `--dry-run` verifies with Cargo and removes registry token variables. After a successful dry run, invoke with neither mode to upload without repeating the build. |
| `templates/commitizen-changelog.j2` | Shared Markdown template with bracketed versions and UTC release dates. Use it with Commitizen's incremental changelog mode. |

Exit status 0 indicates success. Argument errors use status 2. Validation fails with a nonzero status, and a Cargo upload failure propagates its original status and diagnostics. The publisher expects one shared release version among selected packages and supports single crates and workspaces, including registry-versioned internal path dependencies. For independently versioned members, opt in only the packages aligned with the authoritative release version.

## Adopt in another repository

1. Add the public submodule and check out an approved DevOps commit. Commit the gitlink and `.gitmodules` together.

   ```sh
   git submodule add https://github.com/Siderust/DevOps.git .github/devops
   git -C .github/devops checkout --detach APPROVED_COMMIT
   git add .gitmodules .github/devops
   ```

2. Set up repository-local Commitizen configuration. The following example uses a Cargo version, a tracked lockfile, a Markdown changelog and tags such as `v1.2.3`.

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

   The bare version format lets Commitizen recognize headings such as `## [1.2.3] - 2026-01-02`. For an established repository, align the base Cargo version, its existing reachable release tag and the latest changelog entry before enabling rehearsal. Add anchored Commitizen `version_files` entries for workspace-inherited internal dependency requirements and other release-version declarations. List any independent fixture manifest whose lockfile is tracked in both the hook and rehearsal invocation. Test the first adoption in a disposable checkout.

3. Keep workflow entry points under the consumer's `.github/workflows/`. Use Ubuntu 24.04 for the pinned Python build. Check out the PR head with `submodules: recursive`, `persist-credentials: false`, and `fetch-depth: 0` for tag or history checks. Call `./.github/devops/actions/setup-commitizen`. Use a read-only `pull_request` workflow for title and release checks, and pass the event title and base/head SHAs through environment variables. Invoke the shared scripts with shell quoting. Retain the consumer's existing checks, feature matrix, and trigger policy.

4. In a separate publication workflow, allow only the approved tag pattern. Before running publication tooling, compare the actual checkout with the authorized release branch from the remote. Run `--dry-run` without registry credentials, then expose the registry secret only to the upload step. Put the upload job in a GitHub environment where required reviewers or deployment restrictions apply. An explicit automatic allowlist keeps manual targets out when new crates are added. Consumers that publish every eligible workspace crate can use exclusions for manual targets. If a manual path is needed, require explicit selection and any consumer-specific safety checks.

## Initial release

Before adopting Commitizen, commit the intended starting Cargo version and track its lockfile. A first release starts from an untagged checkout with full history. Track a changelog preamble such as `# Changelog`, with no existing release headings or Unreleased section. The adoption PR can introduce the changelog and `.cz.toml` together.

The checked-in Cargo version is the starting point for the first bump. For example, with `0.0.0`, `major_version_zero = true`, and an initial `feat:` commit, Commitizen computes `0.1.0` and creates `v0.1.0`. Use the same preparation commands as for later releases. Keep the new tag local while CI replays the release PR.

For existing releases, the current tag must be reachable from the base and the changelog must start its release entries with the current version. Any existing Git tag makes the repository ineligible for tagless bootstrap, including non-release tags. This conservative rule avoids guessing when the expected historical tag is missing.

## Local development and releases

Use `cz commit` or author English Conventional Commits directly. Initialize existing checkouts with `git submodule sync --recursive` followed by `git submodule update --init --recursive`. Fresh clones can use `git clone --recurse-submodules URL`.

For a release, fetch the authorized branch and tags, start with a clean branch based on its tip, and set `TZ=UTC`. Run `cz bump --yes --dry-run --check-consistency` followed by `cz bump --yes --check-consistency`. Commitizen prepares the bump and tags it locally. Keep the release commit at the tip of the release PR and keep its new tag local. CI replays the bump on its parent using the visible history and compares the resulting changes. It substitutes the original commit's UTC date in the replayed heading before comparing bytes, so later runs can validate the original changelog.

Before proposing the release, use the shared publisher with `--dry-run`. Its branch argument must include the tagged commit, so use the local release-preparation branch for this check only. CI must use the authorized remote-tracking release branch to publish. After the approved PR is merged with the original release commit intact, verify reachability from the freshly fetched authorized branch before pushing the release tag. Keep all existing tags immutable.

## Recovering from a partial publication

1. Inspect the failed job and confirm each expected package and exact release version in crates.io. Wait for successful uploads to appear in the registry index before retrying dependent crates.
2. Identify the still-missing packages. Use the original release tag, exact commit and authorized release branch. Use repeated `--package` arguments for only the missing packages. Keep existing tags and versions intact.
3. Under the same release authorization and approval rules as the original job, run the shared publisher with those packages and `--dry-run` in a job with no registry credentials. After it passes, give only the upload step credentials and invoke the same command with the same packages, omitting `--dry-run`. Cargo resolves the already-published dependencies from the registry.
4. A registry error stops the retry. Check the registry again before selecting another subset. If the registry already has every intended version, record completion without a further upload.

## Updating the pin

Fetch in `.github/devops`, inspect the DevOps changes and checkout the exact reviewed SHA or release tag, then stage the gitlink. Confirm the commit is reachable from a durable remote ref before pushing the consumer change. Merge DevOps first with a merge commit that preserves the exact pinned revision. For an already-squashed PR, keep the old ref durable until every consumer updates its pin. Review the pin update like any other code change and run the consumer's release rehearsal and CI. A normal submodule update checks out the recorded SHA. The `--remote` option is for deliberate upgrades and belongs outside CI.

DevOps follows Semantic Versioning. While the tooling is at 0.x, review minor upgrades for interface changes. Each consumer adopts a new pin independently. Run `bash tests/release.sh` and `bash tests/install.sh` to test DevOps independently.

## Security and troubleshooting

Configure these settings in GitHub before enabling publication.

- Protect the release branch with reviewed PRs and required CI checks. Block force pushes and deletion. Protect release workflow and gitlink changes through code-owner review or equivalent branch policy.
- Restrict creation of version tags to release maintainers. Apply a tag ruleset that blocks updates and deletions, with admin bypass restricted. Release maintainers must confirm the tag points at the approved release commit.
- Configure the publication environment with required reviewers, prevention of self-review and disabled administrator bypass where available. Restrict its deployment refs to the version tag pattern and, if dispatch is used for recovery, the protected release branch.
- Keep the scoped crates.io token only as an environment secret. Grant it only the intended crate permissions. The verification step receives no token, and the upload step receives the secret after the environment checks pass.

PR workflows use read-only checkout and pinned tooling without publication credentials. Pin third-party Actions by SHA. Authorize the exact tagged checkout before initializing its pinned tooling. The rehearsal clone removes its source remote and keeps generated commits and tags local.

- A missing action path usually indicates an uninitialized submodule. Synchronize and initialize it, then check the recorded SHA.
- A missing release tag or branch ref usually indicates a shallow checkout or stale refs. Fetch complete history, the current authorized branch, and tags.
- An unexpected bump or changelog diff usually indicates changed history, a moved base, a different toolchain, or a release commit made outside UTC. Update the preparation branch and regenerate using the pinned tools. Prior entries should be recognized by Commitizen's configured tag formats.
- If Cargo reports an unlocked fixture, check that its manifest is listed in the hook and rehearsal. Resolve any intentional dependency changes in their own reviewed commit before preparing a release.
- If Cargo reports a package already exists, confirm the prior upload in crates.io before retrying. Pass an explicit set of still-unpublished packages when recovering from a partial upload. A registry can limit how many new package versions are accepted in a short period.

See the [governance policy](docs/governance.md) and [repository protections](docs/governance-protection.md) to adopt mandatory checks.

## Reusable Cargo publication

Call `.github/workflows/publish-cargo.yml` at the same reviewed DevOps SHA as the consumer's `.github/devops` gitlink. Keep the tag push and manual recovery triggers in the consumer repository. Set the short release branch name, Rust toolchain, publication environment, space-separated package allowlist, and release tag. For manual recovery, also pass the original commit SHA and the pending packages. The shared workflow only accepts a v-prefixed release tag at an authorized commit.

Create the publication environment in the calling repository. Allow only approved version tags and the protected release branch for recovery, require reviewer approval, and store the scoped registry token as the environment secret `CRATES_IO_TOKEN`. Pass `CRATES_IO_TOKEN: environment-only` in the caller's `secrets` mapping. The literal is a placeholder for GitHub's named secret binding. The environment value overrides it in the upload job, and an empty value or the placeholder fails closed. Keep registry credentials out of repository and organization secrets.

Verification and upload run on separate runners. The upload job repeats authorization and matches the verified commit and package selection before loading tooling. Both jobs use the DevOps gitlink from the original release commit, including recovery dispatched from a newer release branch.

### GitHub Releases and manual FFI publication

Call `publish-github-release.yml` after Cargo publication completes. Pass the
fixed list of required crates, the release tag, and the same DevOps SHA as the
workflow pin. The finalizer reads the version's notes at the tagged commit and
waits until every required crate version is visible on crates.io. The caller
grants `contents: write` only to the finalizer job.

For an existing tag, dispatch from `main` with the original release commit
SHA. A consumer can expose a release-only mode that skips Cargo upload and
runs the same finalizer against the full list of required crates.

For manually approved FFI publication, call `publish-cargo.yml` from a
`workflow_dispatch` caller, restrict the allowlist to its FFI crate, and set
`check-ffi` to that crate. Map the caller's explicit approval to the inverse
of `verify-only`. The unconfirmed dispatch runs verification without
uploading. The consumer controls whether the FFI crate is required for its
GitHub Release.
