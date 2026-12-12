#!/usr/bin/env bash
# Verify a release and use Cargo's native dependency-ordered publication.
set -euo pipefail

usage() {
    echo "Usage: $0 TAG RELEASE_BRANCH_REF [--dry-run] [--check] [--exclude PACKAGE] [--package PACKAGE]" >&2
    exit 2
}
(( $# >= 2 )) || usage
tag=$1
release_ref=$2
shift 2
mode=publish
excludes=()
requested=()
while (( $# )); do
    case "$1" in
        --dry-run|--check) mode=$1; shift ;;
        --exclude) (( $# >= 2 )) || usage; excludes+=("$2"); shift 2 ;;
        --package) (( $# >= 2 )) || usage; requested+=("$2"); shift 2 ;;
        *) usage ;;
    esac
done

cd "$(git rev-parse --show-toplevel)"
if [[ "$release_ref" != refs/heads/* && "$release_ref" != refs/remotes/* ]]; then
    echo "Supply an authorized branch ref." >&2
    exit 1
fi
test -z "$(git status --porcelain)"
expected_tag=$(cz version --project --tag)
version=$(cz version --project)
if [[ "$tag" != "$expected_tag" ]] ||
    [[ "$(git rev-parse --verify "refs/tags/$tag^{commit}")" != "$(git rev-parse HEAD)" ]] ||
    ! git merge-base --is-ancestor HEAD "$release_ref"; then
    echo "Tag $tag must match $expected_tag at HEAD on $release_ref." >&2
    exit 1
fi

metadata=$(cargo metadata --locked --no-deps --format-version 1)
available=$(jq -r '.packages[] | select(.publish == null or (.publish | index("crates-io"))) | .name' <<< "$metadata")
packages=()
if (( ${#requested[@]} == 0 )); then
    mapfile -t requested < <(printf '%s' "$available")
fi
for name in "${requested[@]}"; do
    [[ -n "$name" ]] || continue
    if (( ${#excludes[@]} )) && printf '%s\n' "${excludes[@]}" | grep -Fxq -- "$name"; then
        continue
    fi
    if ! jq -e --arg name "$name" --arg version "$version" \
        'any(.packages[]; .name == $name and .version == $version and
            (.publish == null or (.publish | index("crates-io"))))' <<< "$metadata" >/dev/null; then
        echo "Package $name must be publishable to crates.io at version $version." >&2
        exit 1
    fi
    packages+=(-p "$name")
done

if (( ${#packages[@]} == 0 )); then
    echo "No eligible crates.io packages."
    exit 0
fi
printf 'Validated Cargo packages:'
printf ' %q' "${packages[@]}"
printf '\n'
case "$mode" in
    --check) ;;
    --dry-run) cargo publish --locked --dry-run --registry crates-io "${packages[@]}" ;;
    publish) cargo publish --locked --registry crates-io "${packages[@]}" ;;
esac
