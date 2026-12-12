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

start_consumer initial
write_package . siderust-devops-initial-fixture 'version = "0.0.0"'
printf '# Changelog\n\nNew releases appear below.\n' > CHANGELOG.md
cp CHANGELOG.md "$scratch/initial-preamble"
cat >> .cz.toml <<'TOML'
major_version_zero = true
pre_bump_hooks = ["bash .github/devops/scripts/sync-cargo-lockfiles.sh"]
TOML
mv .cz.toml "$scratch/initial-config"
mv CHANGELOG.md "$scratch/initial-changelog"
cargo generate-lockfile
git add .
git commit -qm 'feat: create an untagged package'
adoption_base=$(git rev-parse HEAD)
mv "$scratch/initial-config" .cz.toml
mv "$scratch/initial-changelog" CHANGELOG.md
git add .
git commit -qm 'ci: adopt Commitizen and seed the changelog'
bash "$devops/scripts/check-release.sh" "$adoption_base" HEAD CHANGELOG.md
base=$(git rev-parse HEAD)
git tag unrelated
expect_failure bash "$devops/scripts/check-release.sh" "$base" HEAD CHANGELOG.md
git tag -d unrelated
sed -i '$a\
## [0.0.0] - 2020-01-02' CHANGELOG.md
git add CHANGELOG.md
git commit -qm 'test: simulate a heading without a release tag'
expect_failure bash "$devops/scripts/check-release.sh" HEAD HEAD CHANGELOG.md
git reset --hard "$base"
git commit -qm 'feat!: introduce the first interface' --allow-empty
cz bump --yes --check-consistency
test "$(cz version --project)" = 0.1.0
git tag -d v0.1.0
sed -Ei '0,/^## \[0\.1\.0\] - /s/^## \[0\.1\.0\] - .*/## [0.1.0] - 2020-01-02/' CHANGELOG.md
git add CHANGELOG.md
git commit --amend --no-edit --date=2020-01-02T12:00:00Z --quiet
bash "$devops/scripts/check-release.sh" "$base" HEAD CHANGELOG.md
head -c "$(wc -c < "$scratch/initial-preamble")" CHANGELOG.md | cmp "$scratch/initial-preamble" -
test -z "$(git tag --list)"

start_consumer legacy_without_notes
write_package . siderust-devops-legacy-fixture 'version = "1.0.0"'
git add .github .gitmodules Cargo.toml src
git commit -qm 'feat: tag a package before adding release tooling'
git tag v1.0.0
cp "$devops/templates/changelog-preamble.md" CHANGELOG.md
echo 'pre_bump_hooks = ["bash .github/devops/scripts/sync-cargo-lockfiles.sh"]' >> .cz.toml
cargo generate-lockfile
git add .
git commit -qm 'ci: adopt the canonical changelog preamble'
bash "$devops/scripts/check-release.sh" HEAD HEAD CHANGELOG.md

start_consumer untagged_with_notes
write_package . siderust-devops-untagged-fixture 'version = "1.0.0"'
sed -i 's/changelog_incremental = true/changelog_incremental = false/' .cz.toml
cat >> .cz.toml <<'TOML'
pre_bump_hooks = [
    "bash .github/devops/scripts/sync-cargo-lockfiles.sh",
    "python3 .github/devops/scripts/sync-release-metadata.py",
]
TOML
mkdir scripts
printf '{"fields":[],"cargo_locks":[]}\n' > scripts/release-sync.json
cargo generate-lockfile
git add .
git commit -qm 'feat: preserve legacy notes before tagging'
expect_failure bash "$devops/scripts/check-release.sh" HEAD HEAD CHANGELOG.md
bash "$devops/scripts/check-release.sh" --allow-untagged-history HEAD HEAD CHANGELOG.md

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

publisher="$devops/scripts/publish-cargo.sh"
leaf=siderust-devops-leaf-fixture
top=siderust-devops-top-fixture
private=siderust-devops-private-fixture

# Model a registry accepting the leaf before rejecting the top. Real Cargo
# metadata still validates the workspace. The fake upload never uses a network.
mkdir "$scratch/mock-bin"
export REAL_CARGO CARGO_CALLS
REAL_CARGO=$(command -v cargo)
CARGO_CALLS="$scratch/cargo-calls"
cat > "$scratch/mock-bin/cargo" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
if [[ "$1" != publish ]]; then
    exec "$REAL_CARGO" "$@"
fi
printf '%s\n' "$*" >> "$CARGO_CALLS"
case " $* " in
    *" --dry-run "*)
        test -z "${CARGO_REGISTRY_TOKEN:-}${CARGO_REGISTRIES_CRATES_IO_TOKEN:-}"
        ;;
    *" -p siderust-devops-leaf-fixture "*)
        printf 'Simulated partial registry publication\n' >&2
        exit 42
        ;;
esac
MOCK
chmod +x "$scratch/mock-bin/cargo"
(
    export PATH="$scratch/mock-bin:$PATH"
    : > "$CARGO_CALLS"
    for flag in --package --exclude; do
        expect_failure bash "$publisher" v2.0.0 refs/heads/main "$flag" nonexistent
        expect_failure bash "$publisher" v2.0.0 refs/heads/main "$flag" "$leaf" "$flag" "$leaf"
        expect_failure bash "$publisher" v2.0.0 refs/heads/main "$flag" --check
    done
    expect_failure bash "$publisher" v2.0.0 refs/heads/main --package "$top" --exclude "$top"
    expect_failure bash "$publisher" v2.0.0 refs/heads/main --package "$top" --exclude "$leaf"
    expect_failure bash "$publisher" v2.0.0 refs/heads/main --dry-run --check
    expect_failure bash "$publisher" v2.0.0 refs/heads/main --dry-run --dry-run
    expect_failure bash "$publisher" v2.0.0 refs/heads/main --exclude "$top" --exclude "$leaf"
    expect_failure bash "$publisher" v2.0.0 refs/heads/main --package "$leaf" --package "$private"
    test ! -s "$CARGO_CALLS"

    original_tag=$(git rev-parse refs/tags/v2.0.0)
    status=0
    bash "$publisher" v2.0.0 refs/heads/main --package "$leaf" --package "$top" || status=$?
    test "$status" -eq 42
    CARGO_REGISTRY_TOKEN=simulation CARGO_REGISTRIES_CRATES_IO_TOKEN=simulation \
        bash "$publisher" v2.0.0 refs/heads/main --package "$top" --dry-run
    bash "$publisher" v2.0.0 refs/heads/main --package "$top"
    cat > "$scratch/expected-calls" <<EXPECTED
publish --locked --no-verify --registry crates-io -p $leaf -p $top
publish --locked --dry-run --registry crates-io -p $top
publish --locked --no-verify --registry crates-io -p $top
EXPECTED
    diff -u "$scratch/expected-calls" "$CARGO_CALLS"
    test "$(git rev-parse refs/tags/v2.0.0)" = "$original_tag"
)

# A plausible version and heading cannot hide a change to the historical text.
git tag -d v2.0.0
sed -i 's/historical release/altered history/' CHANGELOG.md
git add CHANGELOG.md
git commit --amend --no-edit --quiet
expect_failure bash "$devops/scripts/check-release.sh" "$base" HEAD CHANGELOG.md fixture/Cargo.toml

# A new submodule commit is adopted only when the consumer records the new pin.
old_pin=$(git -C "$scratch/devops" rev-parse HEAD)
printf 'Second reviewed revision\n' > "$scratch/devops/README.md"
git -C "$scratch/devops" add README.md
git -C "$scratch/devops" commit -qm 'docs: document the new shared revision'
new_pin=$(git -C "$scratch/devops" rev-parse HEAD)
git clone --quiet --recurse-submodules "$scratch/single" "$scratch/recursive"
cd "$scratch/recursive"
test "$(git -C .github/devops rev-parse HEAD)" = "$old_pin"
git submodule update --init --recursive
test "$(git -C .github/devops rev-parse HEAD)" = "$old_pin"
git -C .github/devops checkout --quiet --detach "$new_pin"
git add .github/devops
git -c user.name='Upgrade test' -c user.email='upgrade@example.invalid' -c commit.gpgsign=false \
    commit -qm 'ci: upgrade the reviewed shared pin'
git clone --quiet --recurse-submodules "$PWD" "$scratch/upgraded"
test "$(git -C "$scratch/upgraded/.github/devops" rev-parse HEAD)" = "$new_pin"
