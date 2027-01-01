#!/usr/bin/env bash
# Integration tests using a language-neutral repository and real Commitizen.
set -euo pipefail
export TZ=UTC LC_ALL=C
tools=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT

reject() {
    if "$@" >"$scratch/rejected" 2>&1; then
        printf 'Unexpected acceptance: %s\n' "$*" >&2
        exit 1
    fi
}

git init --quiet --initial-branch=main "$scratch/consumer"
cd "$scratch/consumer"
git config user.name 'Governance Test'
git config user.email 'governance@example.invalid'
git config commit.gpgsign false
git config tag.gpgsign false
printf 'An example without any language runtime.\n' > README.md
printf '# Changelog\n\n## [1.0.0] - 2020-01-02\n\nInitial release.\n' > CHANGELOG.md
cp "$tools/templates/commitizen-changelog.j2" release.j2
cat > .cz.toml <<'CONFIG'
[tool.commitizen]
name = "cz_conventional_commits"
allowed_prefixes = []
version = "1.0.0"
version_scheme = "semver2"
tag_format = "v$version"
legacy_tag_formats = ["$version"]
update_changelog_on_bump = true
changelog_incremental = true
template = "release.j2"
bump_message = "chore(release): $current_version → $new_version"
CONFIG
git add .
git commit -qm 'Existing history predates adoption'
git tag v1.0.0
base=$(git rev-parse HEAD)
git commit -qm 'feat(api): add a portable feature' --allow-empty
good=$(git rev-parse HEAD)
body='## Summary
Adds a portable option.

## Motivation
Consumers need a common interface.

## Validation
Ran the portable fixture.

## Breaking changes
None.

## Migration
None.'
breaking_body=${body/None./Existing consumers must rename the option.}
breaking_body=${breaking_body/None./Use the replacement option in the next checkout.}

check_pr() {
    jq -n --arg base "$1" --arg head "$2" --arg title "$3" --arg body "$4" \
        '{state:"open",title:$title,body:$body,base:{ref:"main",sha:$base},head:{sha:$head}}' > "$scratch/pr.json"
    shift 4
    bash "$tools/scripts/check-governance.sh" "$scratch/pr.json" "${policy:-$tools/governance/policy.json}" main "$@"
}

check_pr "$base" "$good" 'feat: add an option' "$body"
policy_exit=0
check_pr "$base" "$good" 'update stuff' "$body" > "$scratch/invalid-title" 2>&1 || policy_exit=$?
test "$policy_exit" = 78
tool_exit=0
policy="$scratch/missing-policy.json" check_pr "$base" "$good" 'feat: add an option' "$body" \
    > "$scratch/missing-policy" 2>&1 || tool_exit=$?
test "$tool_exit" != 0
test "$tool_exit" != 78

# Exercise the exact commit range that a successful main push audit receives.
git switch --quiet --detach "$base"
git merge --quiet --no-ff "$good" -m 'feat(api): add a portable feature' -m 'Merge pull request #74.'
integrated=$(git rev-parse HEAD)
bash "$tools/scripts/check-commits.sh" --range "$base..$integrated"
git switch --quiet --detach "$good"
reject check_pr "$base" "$good" 'feat: add an option' '## Summary'
reject check_pr "$base" "$good" 'feat: add an option' "${body/Ran the portable fixture./<!-- todo -->}"
reject check_pr "$base" "$good" 'feat: add an option' "${body/Ran the portable fixture./- [x] Tests passed}"
reject check_pr "$base" "$good" 'feat: add an option' "${body/Ran the portable fixture./TBD}"
reject check_pr "$base" "$good" 'feat: add an option' "$body"$'\n## Summary\nDuplicate.'
reject check_pr "$base" "$good" 'feat!: change the option' "$body"

git commit -qm 'fixup! feat(api): add a portable feature' --allow-empty
git commit -qm 'build: a valid final commit hides nothing' --allow-empty
bad=$(git rev-parse HEAD)
reject check_pr "$base" "$bad" 'fix: improve behavior' "$body"
git switch --quiet --detach "$good"
sed -i 's/version = "1.0.0"/version = "1.0.9"/' .cz.toml
git commit -qam 'chore: edit the version by hand'
reject check_pr "$base" "$(git rev-parse HEAD)" 'chore: edit the version by hand' "$body"
git switch --quiet --detach "$good"
printf '\nAltered history.\n' >> CHANGELOG.md
git commit -qam 'docs: edit the changelog by hand'
reject check_pr "$base" "$(git rev-parse HEAD)" 'docs: edit the changelog by hand' "$body"
git switch --quiet --detach "$good"
sed -i 's/allowed_prefixes = \[\]/allowed_prefixes = ["wip"]/' .cz.toml
git commit -qam 'wip: bypass policy in the proposed configuration'
reject check_pr "$base" "$(git rev-parse HEAD)" 'fix: disguise a nonconforming commit' "$body"

git switch --quiet --detach "$good"
git commit -qm 'fix(api): switch the option' -m 'BREAKING CHANGE: the old option has been removed.' --allow-empty
tip=$(git rev-parse HEAD)
reject check_pr "$base" "$tip" 'fix: switch the option' "$body"
check_pr "$base" "$tip" 'fix: switch the option' "$breaking_body"

# Unversioned policy checks normal PRs without consulting a local template.
(
    policy="$scratch/unversioned.json"
    printf '{"changelog":null,"version_fields":[]}\n' > "$policy"
    check_pr "$base" "$good" 'docs: document usage' "$body"
    reject check_pr "$base" "$good" 'docs: document usage' '## Summary'
    reject check_pr "$base" "$bad" 'docs: document usage' "$body"
    reject check_pr "$base" "$good" 'chore(release): 1.0.0' "$body"
    git commit -qm 'chore(release): 1.0.0' --allow-empty
    unversioned_release=$(git rev-parse HEAD)
    reject check_pr "$tip" "$unversioned_release" 'docs: hide a release commit' "$body"
    printf '{"version_fields":[]}\n' > "$policy"
    reject check_pr "$base" "$good" 'docs: document usage' "$body"
)
git switch --quiet --detach "$tip"

# Validate an actual release exclusively from its parent, without Cargo.
cz bump --yes --check-consistency
release=$(git rev-parse HEAD)
title=$(git show -s --format=%s HEAD)
git tag -d v2.0.0
check_pr "$tip" "$release" "$title" "$body"
reject check_pr "$base" "$release" "$title" "$body"
printf '\nInjected release content.\n' >> README.md
git commit --amend --no-edit --quiet -a
reject check_pr "$tip" "$(git rev-parse HEAD)" "$title" "$body"
test "$(git tag --list)" = v1.0.0

# Archive retains an empty Keep a Changelog section above the releases.
git switch --quiet --detach "$tip"
sed -i '/^## \[1.0.0\]/i ## [Unreleased]\n' CHANGELOG.md
git commit -qam 'docs: retain the unreleased placeholder'
archive_base=$(git rev-parse HEAD)
cz bump --yes --check-consistency
git tag -d v2.0.0
check_pr "$archive_base" "$(git rev-parse HEAD)" "$title" "$body"
sed -i 's/Initial release/Changed history/' CHANGELOG.md
git commit --amend --no-edit --quiet -a
reject check_pr "$archive_base" "$(git rev-parse HEAD)" "$title" "$body"
git switch --quiet --detach "$archive_base"
sed -i '/^## \[1.0.0\]/i ## [0.9.9]' CHANGELOG.md
git commit -qam 'docs: introduce an unexpected first release'
reject bash "$tools/scripts/check-release.sh" HEAD HEAD CHANGELOG.md
grep -Fq 'The latest changelog entry must be [1.0.0]' "$scratch/rejected"

# GitHub settings must bind distinct principals and permit only merge commits.
bash "$tools/scripts/render-rulesets.sh" "$tools/governance/required-checks.json" 101 102 103 104 > "$scratch/rules.json"
jq -e '.repository.allow_merge_commit and (.repository.allow_squash_merge | not) and
    (.repository.allow_rebase_merge | not) and
    (.rulesets[0].bypass_actors == []) and
    (.rulesets[1].bypass_actors[0].bypass_mode == "pull_request")' "$scratch/rules.json" >/dev/null
reject bash "$tools/scripts/render-rulesets.sh" "$tools/governance/required-checks.json" 101 101 103 104

# A trusted source must provide the exact gitlink, independently of community templates.
git init --quiet --initial-branch=main "$scratch/shared"
git -C "$scratch/shared" -c user.name=Fixture -c user.email=fixture@example.invalid -c commit.gpgsign=false commit --allow-empty -qm 'ci: provide shared tooling'
git switch --quiet --detach "$good"
git -c protocol.file.allow=always submodule add --quiet "$scratch/shared" .github/devops
shared_sha=$(git -C "$scratch/shared" rev-parse HEAD)
mkdir -p .github/workflows
printf '    uses: %s/.github/workflows/governance-shared.yml@%s\n' "$scratch/shared" "$shared_sha" > .github/workflows/governance.yml
printf '    uses: %s/.github/workflows/publish-cargo.yml@%s\n' "$scratch/shared" "$shared_sha" > .github/workflows/publish.yml
git add .
git commit -qm 'ci: adopt reviewed shared tooling'
pinned=$(git rev-parse HEAD)
bash "$tools/scripts/check-shared-pin.sh" "$pinned" .github/devops "$scratch/shared" reachable
bash "$tools/scripts/check-shared-pin.sh" "$pinned" .github/devops "$scratch/shared" reachable \
    .github/workflows/governance.yml .github/workflows/publish.yml
reject bash "$tools/scripts/check-shared-pin.sh" "$pinned" .github/devops "$scratch/shared" reachable \
    .github/workflows/governance.yml .github/workflows/governance.yml
reject bash "$tools/scripts/check-shared-pin.sh" "$good" .github/devops "$scratch/shared" reachable
reject bash "$tools/scripts/check-shared-pin.sh" "$pinned" .github/devops "$scratch/alternate" reachable
git update-index --cacheinfo 160000,0000000000000000000000000000000000000001,.github/devops
git commit -qm 'ci: propose a nonexistent pin'
reject bash "$tools/scripts/check-shared-pin.sh" HEAD .github/devops "$scratch/shared" reachable

# A merge message is part of the checked range, even when both parents comply.
git switch --quiet --detach "$good"
git commit -qm 'fix: separate side change' --allow-empty
side=$(git rev-parse HEAD)
git switch --quiet --detach "$good"
git commit -qm 'fix: independent base for merge' --allow-empty
git merge --quiet --no-ff "$side" -m 'Merge branch side'
reject check_pr "$base" "$(git rev-parse HEAD)" 'fix: include side work' "$body"

# Bootstrap preview allows only the canonical preamble on a base without governance.
git init --quiet --initial-branch=main "$scratch/seed"
cd "$scratch/seed"
git config user.name Fixture
git config user.email fixture@example.invalid
git config commit.gpgsign false
git commit --quiet --allow-empty -m 'Initial repository'
seed_base=$(git rev-parse HEAD)
cp "$tools/templates/changelog-preamble.md" CHANGELOG.md
cp "$tools/.cz.toml" .cz.toml
git add .
git commit -qm 'ci: adopt governance'
seed_head=$(git rev-parse HEAD)
reject check_pr "$seed_base" "$seed_head" 'ci: adopt governance' "$body"
check_pr "$seed_base" "$seed_head" 'ci: adopt governance' "$body" --bootstrap-preview
printf '\n## [9.9.9] - 2000-01-01\n' >> CHANGELOG.md
git commit -qam 'docs: inject a fake release'
reject check_pr "$seed_base" "$(git rev-parse HEAD)" 'ci: adopt governance' "$body" --bootstrap-preview
