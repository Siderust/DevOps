#!/usr/bin/env bash
# Finalize an existing tag once every required crate is available.
set -euo pipefail

fail() { printf '%s\n' "$*" >&2; exit 1; }

(( $# == 3 || $# == 4 )) || fail "Usage: $0 TAG RELEASE_COMMIT 'REQUIRED_CRATES' [PYPI_PROJECT]"
tag=$1
expected=$2
[[ "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?(\+[0-9A-Za-z.-]+)?$ ]] ||
    fail "Expected a v-prefixed release version."
[[ "$expected" =~ ^[0-9a-f]{40}$ ]] || fail "Supply the full release commit SHA."
commit=$(git rev-parse --verify "refs/tags/$tag^{commit}") || fail "Missing release tag $tag."
[[ "$commit" == "$expected" ]] || fail "Tag $tag does not match the expected release commit."
git merge-base --is-ancestor "$commit" refs/remotes/origin/main ||
    fail "Tag $tag must be reachable from origin/main."

version=${tag#v}
package_list='^[[:blank:]]*[A-Za-z0-9_][A-Za-z0-9_-]*([[:blank:]]+[A-Za-z0-9_][A-Za-z0-9_-]*)*[[:blank:]]*$'
pypi=${4:-}
[[ -z "$3" || "$3" =~ $package_list ]] || fail "Invalid list of required crates."
[[ -z "$pypi" || "$pypi" =~ ^[A-Za-z0-9][A-Za-z0-9_.-]*$ ]] || fail "Invalid PyPI project."
[[ -n "$3" || -n "$pypi" ]] || fail "Configure at least one required package."
read -r -a packages <<< "$3"

notes=$(mktemp)
trap 'rm -f -- "$notes"' EXIT
git show "$commit:CHANGELOG.md" | awk -v heading="## [$version]" '
    $0 == heading || index($0, heading " - ") == 1 { matches++; selected=1; next }
    /^## / { selected=0 }
    selected { print }
    END { if (matches != 1) exit 1 }
' > "$notes" || fail "Expected exactly one changelog section for $version."
grep -q '[^[:space:]]' "$notes" || fail "Changelog section for $version is empty."

: "${GITHUB_REPOSITORY:?Set the GitHub repository.}"
existing=$(gh api --paginate --slurp "repos/$GITHUB_REPOSITORY/releases?per_page=100" |
    jq -ce --arg tag "$tag" '[.[][] | select(.tag_name == $tag)] | if length <= 1 then . else error("Duplicate releases") end')
if jq -e 'any(.[]; .draft == false)' <<< "$existing" >/dev/null; then
    printf 'GitHub Release %s already exists.\n' "$tag"
    exit 0
fi

crate_visible() {
    local package=${1,,} index_path
    case "${#package}" in
        1|2) index_path="${#package}/$package" ;;
        3) index_path="3/${package:0:1}/$package" ;;
        *) index_path="${package:0:2}/${package:2:2}/$package" ;;
    esac
    curl -fsS --max-time 10 "https://index.crates.io/$index_path" |
        jq -es --arg version "$version" 'any(.[]; .vers == $version and .yanked == false)' >/dev/null
}

attempts=${RELEASE_INDEX_ATTEMPTS:-12}
interval=${RELEASE_INDEX_INTERVAL:-10}
[[ "$attempts" =~ ^[1-9][0-9]*$ && "$interval" =~ ^[0-9]+$ ]] ||
    fail "Invalid registry polling settings."
for (( attempt=1; attempt<=attempts; attempt++ )); do
    missing=()
    for package in "${packages[@]}"; do
        crate_visible "$package" || missing+=("$package")
    done
    if [[ -n "$pypi" ]]; then
        if ! curl -fsS --max-time 10 "https://pypi.org/pypi/$pypi/$version/json" |
            jq -e --arg version "$version" '.info.version == $version and any(.urls[]; .yanked == false)' >/dev/null; then
            missing+=("PyPI:$pypi")
        fi
    fi
    (( ${#missing[@]} )) || break
    if (( attempt == attempts )); then
        fail "Version $version is missing or yanked for: ${missing[*]}"
    fi
    sleep "$interval"
done

remote=$(git ls-remote --exit-code origin "refs/tags/$tag" "refs/tags/$tag^{}") ||
    fail "Release tag $tag is missing on origin."
remote_commit=$(awk -v ref="refs/tags/$tag" '
    $2 == ref { direct=$1 }
    $2 == ref "^{}" { peeled=$1 }
    END { print (peeled ? peeled : direct) }
' <<< "$remote")
[[ "$remote_commit" == "$commit" ]] || fail "Remote release tag $tag changed."

prerelease=false
[[ "${version%%+*}" != *-* ]] || prerelease=true
if [[ "$(jq length <<< "$existing")" == 1 ]]; then
    id=$(jq -er '.[0].id' <<< "$existing")
    draft_args=()
    if [[ "${GITHUB_EVENT_NAME:-}" == workflow_dispatch ]]; then draft_args+=(-f make_latest=false); fi
    gh api --method PATCH "repos/$GITHUB_REPOSITORY/releases/$id" \
        -F "body=@$notes" -F draft=false -F "prerelease=$prerelease" "${draft_args[@]}" --jq .html_url
else
    args=()
    if "$prerelease"; then args+=(--prerelease); fi
    if [[ "${GITHUB_EVENT_NAME:-}" == workflow_dispatch ]]; then args+=(--latest=false); fi
    gh release create "$tag" --repo "$GITHUB_REPOSITORY" --verify-tag --title "$tag" --notes-file "$notes" "${args[@]}"
fi
