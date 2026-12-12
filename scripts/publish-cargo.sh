#!/usr/bin/env bash
# Verify a release and use Cargo's native dependency-ordered publication.
set -euo pipefail

usage() {
    echo "Usage: $0 TAG RELEASE_BRANCH_REF [--dry-run | --check] [--exclude PACKAGE ... | --package PACKAGE ...]" >&2
    exit 2
}

fail() {
    printf '%s\n' "$*" >&2
    exit 1
}

(( $# >= 2 )) || usage
tag=$1
release_ref=$2
shift 2
mode=publish
excludes=()
requested=()
declare -A package_args=()
while (( $# )); do
    case "$1" in
        --dry-run|--check)
            [[ "$mode" == publish ]] || usage
            mode=$1
            shift
            ;;
        --exclude|--package)
            (( $# >= 2 )) && [[ "$2" =~ ^[[:alnum:]_][[:alnum:]_-]*$ ]] || usage
            if [[ ${package_args[$2]+selected} ]]; then
                echo "Duplicate package argument: $2" >&2
                usage
            fi
            package_args[$2]=1
            if [[ "$1" == --exclude ]]; then
                excludes+=("$2")
            else
                requested+=("$2")
            fi
            shift 2
            ;;
        *) usage ;;
    esac
done
if (( ${#excludes[@]} && ${#requested[@]} )); then
    echo "Choose either explicit packages or exclusions." >&2
    usage
fi

if [[ "$release_ref" != refs/heads/* && "$release_ref" != refs/remotes/* ]]; then
    usage
fi
git check-ref-format "refs/tags/$tag" && git check-ref-format "$release_ref" || usage
cd "$(git rev-parse --show-toplevel)"
[[ -z "$(git status --porcelain)" ]] || fail "Check out the release with a clean worktree."
expected_tag=$(cz version --project --tag)
version=$(cz version --project)
tagged_commit=$(git rev-parse --verify "refs/tags/$tag^{commit}") || fail "Fetch the original release tag $tag."
if [[ "$tag" != "$expected_tag" || "$tagged_commit" != "$(git rev-parse HEAD)" ]] ||
    ! git merge-base --is-ancestor "$tagged_commit" "$release_ref"; then
    fail "Tag $tag must match $expected_tag at HEAD on $release_ref."
fi

metadata=$(cargo metadata --locked --no-deps --format-version 1)
for name in "${requested[@]}" "${excludes[@]}"; do
    jq -e --arg name "$name" 'any(.packages[]; .name == $name)' <<< "$metadata" >/dev/null ||
        fail "Unknown Cargo workspace package: $name."
done

if (( ${#requested[@]} == 0 )); then
    available=$(jq -r '.packages[] | select(.publish == null or (.publish | index("crates-io"))) | .name' <<< "$metadata")
    if [[ -n "$available" ]]; then
        mapfile -t requested <<< "$available"
    fi
fi
packages=()
for name in "${requested[@]}"; do
    if [[ ${package_args[$name]+excluded} ]] && (( ${#excludes[@]} )); then
        continue
    fi
    jq -e --arg name "$name" --arg version "$version" \
        'any(.packages[]; .name == $name and .version == $version and
            (.publish == null or (.publish | index("crates-io"))))' <<< "$metadata" >/dev/null ||
        fail "Package $name must be publishable to crates.io at version $version."
    packages+=(-p "$name")
done

(( ${#packages[@]} )) || fail "No eligible crates.io packages remain after selection."
printf 'Validated Cargo packages:'
printf ' %q' "${packages[@]}"
printf '\n'
case "$mode" in
    --check) ;;
    --dry-run)
        env -u CARGO_REGISTRY_TOKEN -u CARGO_REGISTRIES_CRATES_IO_TOKEN \
            cargo publish --locked --dry-run --registry crates-io "${packages[@]}"
        ;;
    publish)
        # Verification belongs in the credential-free dry run.
        cargo publish --locked --no-verify --registry crates-io "${packages[@]}"
        ;;
esac
