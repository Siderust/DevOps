#!/usr/bin/env bash
# Verify a fixed public submodule source and test the recorded object.
set -euo pipefail

if (( $# < 4 || $# > 6 )); then
    echo "Usage: $0 REVISION PATH CANONICAL_URL MODE [GOVERNANCE_WORKFLOW [PUBLICATION_WORKFLOW]]" >&2
    exit 2
fi
revision=$1
path=$2
url=$3
mode=$4
[[ "$mode" == reachable || "$mode" == available ]]
entry=$(git ls-tree "$revision" -- "${path}")
read -r permissions type oid _ <<< "$entry"
if [[ "$permissions" != 160000 || "$type" != commit || ! "$oid" =~ ^[0-9a-f]{40}$ ]] ||
    [[ "$(git config --blob "$revision:.gitmodules" --get "submodule.$path.path")" != "$path" ]] ||
    [[ "$(git config --blob "$revision:.gitmodules" --get "submodule.$path.url")" != "$url" ]]; then
    echo "Expected a gitlink at $path using $url." >&2
    exit 1
fi
check_workflow() {
    local workflow=$1 shared_workflow=$2 repository expected
    [[ -n "$workflow" ]] || return 0
    repository=${url#https://github.com/}
    expected="uses: ${repository%.git}/.github/workflows/$shared_workflow@$oid"
    if ! git show "$revision:$workflow" | sed -E 's/^[[:space:]]*//' | grep -Fx "$expected" >/dev/null; then
        echo "$workflow must call the shared workflow at the same SHA as the gitlink." >&2
        exit 1
    fi
}
check_workflow "${5:-}" governance-shared.yml
check_workflow "${6:-}" publish-cargo.yml

scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
git init --quiet --bare "$scratch"
if [[ "$mode" == reachable ]]; then
    git -C "$scratch" fetch --quiet --no-tags -- "$url" refs/heads/main
    git -C "$scratch" merge-base --is-ancestor "$oid" FETCH_HEAD ||
        { echo "$path must point to a revision reachable from the DevOps main branch." >&2; exit 1; }
else
    git -C "$scratch" fetch --quiet --no-tags -- "$url" "$oid"
    [[ "$(git -C "$scratch" rev-parse FETCH_HEAD)" == "$oid" ]]
fi
if ! cmp <(git show "$revision:.github/pull_request_template.md") \
    <(git -C "$scratch" show "$oid:.github/pull_request_template.md"); then
    echo "Regenerate the PR template from the pinned DevOps revision." >&2
    exit 1
fi
git cat-file -e "$revision:.github/pull_request_template.md"
git -C "$scratch" cat-file -e "$oid:.github/pull_request_template.md"
