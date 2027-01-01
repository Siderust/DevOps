#!/usr/bin/env bash
# Rehearse a bump or replay a prepared release in a disposable local clone.
set -euo pipefail
export TZ=UTC LC_ALL=C

fail() {
    printf '%s\n' "$*" >&2
    exit 78
}

# Commitizen preserves a leading Keep a Changelog placeholder. Skip only
# that exact first heading, retaining physical line numbers for date replay.
first_release_heading() {
    awk '/^## \[/ {
        if (++count == 1 && $0 == "## [Unreleased]") next
        print NR ":" $0
        exit
    }' "$1"
}

governed=false
if [[ "${1:-}" == --governed ]]; then
    governed=true
    shift
fi
if (( $# < 3 )); then
    echo "Usage: $0 [--governed] BASE HEAD CHANGELOG [FIXTURE_MANIFEST ...]" >&2
    exit 2
fi
base=$(git rev-parse --verify --end-of-options "$1^{commit}")
head=$(git rev-parse --verify --end-of-options "$2^{commit}")
changelog=$3
shift 3
scripts=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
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
previous=(cz)
if [[ ! -f .cz.toml ]]; then
    ! "$governed" || fail "Governed replay requires an adopted base Commitizen configuration."
    # A prepared release may carry its new version in the configuration.
    config_commit=$head
    if [[ "$(git show -s --format=%s "$head")" == 'chore(release): '* ]] &&
        git cat-file -e "$head^:.cz.toml" 2>/dev/null; then
        config_commit="$head^"
    fi
    git show "$config_commit:.cz.toml" > "$scratch/consumer.cz.toml"
    previous=(cz --config "$scratch/consumer.cz.toml")
fi
previous_version=$("${previous[@]}" version --project)
previous_tag=$("${previous[@]}" version --project --tag)
base_has_changelog=false
if git cat-file -e "$base:$changelog"; then
    base_has_changelog=true
    git show "$base:$changelog" > "$scratch/base-changelog"
fi

git for-each-ref --format='%(objectname) %(refname)' refs/tags > "$scratch/tags"
historical_heading=
if [[ -s "$scratch/tags" ]]; then
    git merge-base --is-ancestor "refs/tags/$previous_tag" "$base" ||
        fail "Expected existing release tag $previous_tag on the base history. Fetch full history and tags."
    "$base_has_changelog" || fail "A tagged release requires an existing changelog."
    historical_heading=$(first_release_heading "$scratch/base-changelog")
    historical_heading=${historical_heading#*:}
    if [[ -z "$historical_heading" ]]; then
        ! git cat-file -e "refs/tags/$previous_tag:$changelog" 2>/dev/null &&
            cmp -s "$scratch/base-changelog" "$scripts/../templates/changelog-preamble.md" ||
            fail "Only a tag that predates the changelog can use the canonical preamble."
    else
        [[ "$historical_heading" == "## [$previous_version]" || "$historical_heading" == "## [$previous_version] - "* ]] ||
            fail "The latest changelog entry must be [$previous_version]."
    fi
fi

prepared=false
if "$governed"; then
    [[ "$(git show -s --format=%P "$head")" == "$base" ]] ||
        fail "A governed release must consist of one Commitizen commit on the exact approved base."
    prepared=true
    git show "$head:$changelog" > "$scratch/proposed-changelog"
    release_date=$(date --utc -d "@$(git show -s --format=%at "$head")" +%F)
else
    git checkout --quiet --detach "$head"
    version=$(cz version --project)
    tag=$(cz version --project --tag)
fi
if ! "$governed" && [[ "$version" != "$previous_version" ]]; then
    prepared=true
    test "$(git rev-list --parents -n 1 "$head" | wc -w)" -eq 2 ||
        fail "The prepared release must have exactly one parent."
    parent=$(git rev-parse HEAD^)
    git merge-base --is-ancestor "$base" "$parent" ||
        fail "Prepare the release on top of the current base."
    git show "$head:$changelog" > "$scratch/proposed-changelog"
    release_date=$(date --utc -d "@$(git show -s --format=%at "$head")" +%F)
    git checkout --quiet --detach "$parent"
fi

[[ "$(cz version --project)" == "$previous_version" && "$(cz version --project --tag)" == "$previous_tag" ]] ||
    fail "The release source must use the base version and tag format."
git show "HEAD:$changelog" > "$scratch/source-changelog" ||
    fail "Commit a changelog preamble before preparing the first release."
if "$base_has_changelog"; then
    cmp "$changelog" "$scratch/base-changelog" ||
        fail "The existing changelog must be preserved before Commitizen runs."
fi
if [[ -n "$historical_heading" ]]; then
    git merge-base --is-ancestor "refs/tags/$previous_tag" HEAD ||
        fail "The release source is missing the previous tagged release."
elif [[ -z "$historical_heading" ]] && grep -q '^## \[' "$changelog"; then
    fail "An untagged project must start with a changelog preamble without bracketed release headings."
fi

git submodule update --init --recursive
if ! "$prepared"; then
    git commit --quiet --allow-empty -m 'fix: release rehearsal only'
fi

cz bump --yes --dry-run --check-consistency
test -z "$(git status --porcelain)"
git for-each-ref --format='%(objectname) %(refname)' refs/tags | diff -u "$scratch/tags" -

before_date=$(date --utc +%F)
cz bump --yes --check-consistency
new_tag=$(cz version --project --tag)
new_version=$(cz version --project)
[[ "$new_tag" != "$previous_tag" && "$new_version" != "$previous_version" ]] ||
    fail "Commitizen must generate a new version and tag."
new_heading=$(first_release_heading "$changelog")
[[ -n "$new_heading" ]] || fail "Commitizen did not generate a release heading."
heading_date=${new_heading##* - }
[[ "${new_heading#*:}" == "## [$new_version] - $heading_date" &&
    ( "$heading_date" == "$before_date" || "$heading_date" == "$(date --utc +%F)" ) ]] ||
    fail "Commitizen generated an unexpected release heading."
test "$(git rev-parse "refs/tags/$new_tag^{commit}")" = "$(git rev-parse HEAD)"
git tag -d "$new_tag"
git for-each-ref --format='%(objectname) %(refname)' refs/tags | diff -u "$scratch/tags" -

if [[ -n "$historical_heading" ]]; then
    awk -v heading="$historical_heading" '$0 == heading { historical = 1 } historical' "$changelog" |
        diff -u <(awk -v heading="$historical_heading" '$0 == heading { historical = 1 } historical' "$scratch/source-changelog") -
else
    head -c "$(wc -c < "$scratch/source-changelog")" "$changelog" | cmp "$scratch/source-changelog" -
fi

if "$prepared"; then
    if ! "$governed"; then
        [[ "$new_version" == "$version" && "$new_tag" == "$tag" ]] ||
            fail "Commitizen reproduced $new_tag instead of the proposed $tag."
    fi
    test "$(git show -s --format=%B HEAD)" = "$(git show -s --format=%B "$head")"
    git diff --exit-code HEAD "$head" -- . ":(exclude,literal)$changelog"
    # The release commit records the original UTC date, independently of replay time.
    sed "${new_heading%%:*}s/$heading_date\$/$release_date/" "$changelog" |
        diff -u "$scratch/proposed-changelog" -
fi

if ! "$governed"; then
    cargo metadata --locked --format-version 1 >/dev/null
    for manifest in "$@"; do
        cargo metadata --locked --format-version 1 --manifest-path "$manifest" >/dev/null
    done
fi
test -z "$(git status --porcelain)"
