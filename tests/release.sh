#!/usr/bin/env bash
# End-to-end tests with throwaway Git repositories and public-registry dry runs.
set -euo pipefail
export TZ=UTC LC_ALL=C
export GIT_ALLOW_PROTOCOL=file:https
devops=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
export CARGO_TARGET_DIR="$scratch/target"

expect_failure() {
    if "$@"; then
        printf 'Unexpected success: %s\n' "$*" >&2
        exit 1
    fi
}

init_repo() {
    git init --quiet --initial-branch=main "$1"
    git -C "$1" config user.name 'DevOps test'
    git -C "$1" config user.email 'devops-test@example.invalid'
    git -C "$1" config commit.gpgsign false
    git -C "$1" config tag.gpgsign false
}

init_repo "$scratch/devops"
cp -r "$devops/scripts" "$devops/templates" "$scratch/devops"
git -C "$scratch/devops" add .
git -C "$scratch/devops" commit -qm 'feat: add pinned tooling'

write_package() {
    local dir=$1 name=$2 version=$3
    mkdir -p "$dir/src"
    cat > "$dir/Cargo.toml" <<TOML
[package]
name = "$name"
$version
edition = "2021"
license = "BSD-3-Clause"
description = "Representative test fixture for shared tooling"
TOML
    echo 'pub fn value() -> u8 { 1 }' > "$dir/src/lib.rs"
}

start_consumer() {
    init_repo "$scratch/$1"
    cd "$scratch/$1"
    git submodule add --quiet "$scratch/devops" .github/devops
    cat > .cz.toml <<'TOML'
[tool.commitizen]
name = "cz_conventional_commits"
allowed_prefixes = []
version_provider = "cargo"
version_scheme = "semver2"
tag_format = "v$version"
legacy_tag_formats = ["$version"]
changelog_incremental = true
update_changelog_on_bump = true
template = ".github/devops/templates/commitizen-changelog.j2"
bump_message = "chore(release): $current_version → $new_version"
TOML
    printf '# Changelog\n\n## [1.0.0] - 2020-01-02\n\n- historical release\n' > CHANGELOG.md
    cp CHANGELOG.md "$scratch/original-changelog"
}

initial_release() {
    cargo generate-lockfile
    git add .
    git commit -qm 'feat: initial package'
    git tag -a v1.0.0 -m 'Historical annotated tag'
}

start_consumer single
write_package . siderust-devops-single-fixture 'version = "1.0.0"'
echo 'pre_bump_hooks = ["bash .github/devops/scripts/sync-cargo-lockfiles.sh"]' >> .cz.toml
mv .cz.toml "$scratch/consumer.cz.toml"
initial_release
old=$(git rev-parse refs/tags/v1.0.0)
mv "$scratch/consumer.cz.toml" .cz.toml
git add .cz.toml
git commit -qm 'fix: preserve package behavior'
git clone --quiet --no-local "$PWD" "$scratch/fresh"
(
    cd "$scratch/fresh/src"
    test ! -e ../.github/devops/scripts/check-release.sh
    bash "$devops/scripts/check-release.sh" HEAD^ HEAD CHANGELOG.md
    test ! -e ../.github/devops/scripts/check-release.sh
    test "$(git rev-parse refs/tags/v1.0.0)" = "$old"
    test -z "$(git status --porcelain)"
)
(
    cd src
    bash "$devops/scripts/check-pr-title.sh" 'feat(test): add package'
    bash "$devops/scripts/check-pr-title.sh" 'fix!: change interface'
    expect_failure bash "$devops/scripts/check-pr-title.sh" 'Merge branch main'
)
base=$(git rev-parse HEAD)
cz bump --yes --check-consistency
test "$(cz version --project)" = 1.0.1
git tag -d v1.0.1
bash "$devops/scripts/check-release.sh" "$base" HEAD CHANGELOG.md
git tag v1.0.1
tail -n 3 CHANGELOG.md | diff -u <(tail -n 3 "$scratch/original-changelog") -
test "$(git rev-parse refs/tags/v1.0.0)" = "$old"
git branch unauthorized "$base"
expect_failure bash "$devops/scripts/publish-cargo.sh" v1.0.1 refs/heads/unauthorized --check
expect_failure bash "$devops/scripts/publish-cargo.sh" v1.0.0 refs/heads/main --check
git tag -f v1.0.1 "$base"
expect_failure bash "$devops/scripts/publish-cargo.sh" v1.0.1 refs/heads/main --check
git tag -f v1.0.1
bash "$devops/scripts/publish-cargo.sh" v1.0.1 refs/heads/main --dry-run

start_consumer workspace
cat > Cargo.toml <<'TOML'
[workspace]
members = ["leaf", "top", "private"]
exclude = ["fixture"]
resolver = "2"
[workspace.package]
version = "1.0.0"
[workspace.dependencies]
siderust-devops-leaf-fixture = { version = "1.0.0", path = "leaf" }
TOML
write_package leaf siderust-devops-leaf-fixture 'version.workspace = true'
write_package top siderust-devops-top-fixture 'version.workspace = true'
write_package private siderust-devops-private-fixture 'version.workspace = true'
write_package fixture siderust-devops-path-fixture 'version = "0.1.0"'
cat >> top/Cargo.toml <<'TOML'
[dependencies]
siderust-devops-leaf-fixture.workspace = true
TOML
echo 'publish = false' >> private/Cargo.toml
cat >> fixture/Cargo.toml <<'TOML'
[dependencies]
siderust-devops-leaf-fixture = { path = "../leaf" }
TOML
cat >> .cz.toml <<'TOML'
version_files = ["Cargo.toml:^siderust-devops-leaf-fixture = "]
pre_bump_hooks = ["bash .github/devops/scripts/sync-cargo-lockfiles.sh fixture/Cargo.toml"]
TOML
cargo generate-lockfile --manifest-path fixture/Cargo.toml
initial_release
old=$(git rev-parse refs/tags/v1.0.0)

for scenario in '1.1.0|feat: add an interface' '2.0.0|feat!: replace the interface'; do
    version=${scenario%%|*}
    git commit -qm "${scenario#*|}" --allow-empty
    base=$(git rev-parse HEAD)
    cz bump --yes --check-consistency
    test "$(cz version --project)" = "$version"
    git tag -d "v$version"
    bash "$devops/scripts/check-release.sh" "$base" HEAD CHANGELOG.md fixture/Cargo.toml
    git tag "v$version"
done
test "$(git rev-parse refs/tags/v1.0.0)" = "$old"
tail -n 3 CHANGELOG.md | diff -u <(tail -n 3 "$scratch/original-changelog") -
cargo metadata --locked --format-version 1 --manifest-path fixture/Cargo.toml >/dev/null
expect_failure bash "$devops/scripts/publish-cargo.sh" v2.0.0 refs/heads/main --package siderust-devops-private-fixture --check
bash "$devops/scripts/publish-cargo.sh" v2.0.0 refs/heads/main --exclude siderust-devops-top-fixture --check
bash "$devops/scripts/publish-cargo.sh" v2.0.0 refs/heads/main --dry-run

# A plausible version and heading cannot hide a change to the historical text.
git tag -d v2.0.0
sed -i 's/historical release/altered history/' CHANGELOG.md
git add CHANGELOG.md
git commit --amend --no-edit --quiet
expect_failure bash "$devops/scripts/check-release.sh" "$base" HEAD CHANGELOG.md fixture/Cargo.toml
