#!/usr/bin/env bash
# Rehearse a bump or replay a prepared release in a disposable local clone.
set -euo pipefail
export TZ=UTC LC_ALL=C

if (( $# < 3 )); then
    echo "Usage: $0 BASE HEAD CHANGELOG [FIXTURE_MANIFEST ...]" >&2
    exit 2
fi
base=$(git rev-parse --verify --end-of-options "$1^{commit}")
head=$(git rev-parse --verify --end-of-options "$2^{commit}")
changelog=$3
shift 3
root=$(git rev-parse --show-toplevel)
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT

git clone --quiet --shared --no-checkout -- "$root" "$scratch/repo"
cd "$scratch/repo"
git remote remove origin
git config user.name "Release rehearsal"
git config user.email "release-rehearsal@example.invalid"
git config commit.gpgsign false
git config tag.gpgsign false
git config core.hooksPath /dev/null

git checkout --quiet --detach "$base"
if [[ -f .cz.toml ]]; then
    previous=(cz)
else
    # First adoption: read the base Cargo version with the proposed configuration.
    git show "$head:.cz.toml" > "$scratch/consumer.cz.toml"
    previous=(cz --config "$scratch/consumer.cz.toml")
fi
previous_version=$("${previous[@]}" version --project)
previous_tag=$("${previous[@]}" version --project --tag)
git show "HEAD:$changelog" > "$scratch/previous-changelog"

git checkout --quiet --detach "$head"
version=$(cz version --project)
tag=$(cz version --project --tag)
if [[ "$version" == "$previous_version" ]]; then
    cmp "$changelog" "$scratch/previous-changelog"
    git submodule update --init --recursive
    git commit --quiet --allow-empty -m 'fix: release rehearsal only'
else
    test "$(git rev-list --parents -n 1 "$head" | wc -w)" -eq 2
    parent=$(git rev-parse HEAD^)
    git merge-base --is-ancestor "$base" "$parent"
    git show "$head:$changelog" > "$scratch/proposed-changelog"
    release_date=$(date --utc -d "@$(git show -s --format=%at "$head")" +%F)
    git checkout --quiet --detach "$parent"
    test "$(cz version --project)" = "$previous_version"
    test "$(cz version --project --tag)" = "$previous_tag"
    cmp "$changelog" "$scratch/previous-changelog"
    git submodule update --init --recursive
fi

git merge-base --is-ancestor "refs/tags/$previous_tag" HEAD
git for-each-ref --format='%(objectname) %(refname)' refs/tags > "$scratch/tags"
cz bump --dry-run --check-consistency
test -z "$(git status --porcelain)"
git for-each-ref --format='%(objectname) %(refname)' refs/tags | diff -u "$scratch/tags" -

cz bump --yes --check-consistency
new_tag=$(cz version --project --tag)
test "$new_tag" != "$previous_tag"
new_version=$(cz version --project)
test "$(grep -m1 '^## \[' "$changelog")" = "## [$new_version] - $(date --utc +%F)"
test "$(git rev-parse "refs/tags/$new_tag^{commit}")" = "$(git rev-parse HEAD)"
git tag -d "$new_tag"
historical_heading=$(grep -m1 '^## \[' "$scratch/previous-changelog")
awk -v heading="$historical_heading" '$0 == heading { historical = 1 } historical' "$changelog" |
    diff -u <(awk -v heading="$historical_heading" '$0 == heading { historical = 1 } historical' "$scratch/previous-changelog") -
git for-each-ref --format='%(objectname) %(refname)' refs/tags | diff -u "$scratch/tags" -

if [[ "$version" != "$previous_version" ]]; then
    test "$new_version" = "$version"
    test "$new_tag" = "$tag"
    test "$(git show -s --format=%B HEAD)" = "$(git show -s --format=%B "$head")"
    git diff --exit-code HEAD "$head" -- . ":(exclude,literal)$changelog"
    # Commitizen dates the new entry using today's date. Substitute the original
    # release commit's UTC date in the generated heading before comparing bytes.
    today=$(date --utc +%F)
    sed -E "0,/^## \\[.*\\] - $today\$/s/^(## \\[.*\\] - )$today\$/\\1$release_date/" \
        "$changelog" | diff -u "$scratch/proposed-changelog" -
fi

cargo metadata --locked --format-version 1 >/dev/null
for manifest in "$@"; do
    cargo metadata --locked --format-version 1 --manifest-path "$manifest" >/dev/null
done
test -z "$(git status --porcelain)"
