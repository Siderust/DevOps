#!/usr/bin/env bash
# Read candidate Git objects and PR metadata. Execute only approved base tooling.
set -euo pipefail
export LC_ALL=C

fail() { printf '%s\n' "$*" >&2; exit 78; }
if (( $# < 3 || $# > 4 )) || [[ "${4:---bootstrap-preview}" != --bootstrap-preview ]]; then
    echo "Usage: $0 PR_JSON POLICY_JSON DEFAULT_BRANCH [--bootstrap-preview]" >&2
    exit 2
fi
pr=$1
policy=$2
default_branch=$3
scripts=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
base=$(jq -er '.base.sha | select(test("^[0-9a-f]{40}$"))' "$pr")
head=$(jq -er '.head.sha | select(test("^[0-9a-f]{40}$"))' "$pr")
title=$(jq -er '.title | select(type == "string" and length > 0)' "$pr")
[[ "$(jq -r '.state' "$pr")" == open && "$(jq -r '.base.ref' "$pr")" == "$default_branch" ]] ||
    fail "Governance requires an open PR targeting $default_branch."
git cat-file -e "$base^{commit}"
git cat-file -e "$head^{commit}"
base_of_changes=$(git merge-base "$base" "$head")
[[ "$base_of_changes" != "$head" ]] || fail "No new commits in the proposed PR."
bootstrap=false
if (( $# == 4 )) && ! git cat-file -e "$base:$policy" 2>/dev/null &&
    ! git cat-file -e "$base:.cz.toml" 2>/dev/null; then
    bootstrap=true
fi

bash "$scripts/check-commits.sh" --title "$title"
bash "$scripts/check-commits.sh" --range "$base..$head"
subjects=$(git log --format=%s "$base..$head")
messages=$(git log --format=%B "$base..$head")
breaking=false
if [[ "$title" =~ ^[^[:space:]]+!:[[:space:]] ]] ||
    grep -Eq '^[^[:space:]]+!:[[:space:]]' <<< "$subjects" ||
    grep -Eq '^BREAKING[- ]CHANGE:[[:space:]]' <<< "$messages"; then
    breaking=true
fi

body_status=0
jq -r '.body // ""' "$pr" | awk -v breaking="$breaking" '
    BEGIN {
        count = split("Summary|Motivation|Validation|Breaking changes|Migration", required, "|")
    }
    {
        line = $0
        while (comment || index(line, "<!--")) {
            if (!comment) {
                start = index(line, "<!--")
                prefix = substr(line, 1, start - 1)
                line = substr(line, start + 4)
            } else {
                prefix = ""
            }
            end = index(line, "-->")
            if (!end) { comment = 1; line = prefix; break }
            line = prefix substr(line, end + 3)
            comment = 0
        }
        if (line ~ /^[[:space:]]*[```~~~][```~~~][```~~~]/) { fenced = !fenced; next }
        if (!fenced && line ~ /^##[[:space:]]+/) {
            section = line
            sub(/^##[[:space:]]+/, "", section)
            sub(/[[:space:]]+$/, "", section)
            headings[section]++
            next
        }
        if (section != "") {
            text = tolower(line)
            gsub(/^[[:space:]`*_>-]+|[[:space:]`*_]+$/, "", text)
            if (text ~ /^[[:space:]]*\[[x ]\]/ || text !~ /[[:alnum:]]/) next
            if (text ~ /^(todo|tbd|placeholder|n\/a|na|pending|fill in)[. ]*$/) next
            if (text ~ /^(none|no|not applicable)[. ]*$/) { absent[section] = 1; next }
            content[section] = 1
        }
    }
    END {
        for (i = 1; i <= count; i++) {
            section = required[i]
            permits_none = i >= 4 && breaking == "false"
            if (headings[section] != 1 || (!content[section] && !(permits_none && absent[section]))) {
                printf "Provide one ## %s section with a substantive answer.\n", section > "/dev/stderr"
                status = 1
            }
        }
        exit status
    }
' || body_status=$?
if [[ "$body_status" == 1 ]]; then
    fail "The PR description does not meet the governance policy."
fi
if [[ "$body_status" != 0 ]]; then exit "$body_status"; fi

fields=$(jq -cer '.version_fields | select(type == "array")' "$policy")
# Require an explicit null and no protected version fields for unversioned consumers.
if jq -e 'has("changelog") and .changelog == null and .version_fields == []' "$policy" >/dev/null; then
    if [[ "$title" == 'chore(release): '* ]] || grep -q '^chore(release): ' <<< "$subjects"; then
        fail "Release PRs and release commits are unavailable for this unversioned repository."
    fi
    printf 'Governance passed for %s against %s.\n' "$head" "$base"
    exit 0
fi

changelog=$(jq -er '.changelog | select(type == "string" and length > 0)' "$policy")
if [[ "$title" == 'chore(release): '* ]]; then
    [[ "$title" == "$(git show -s --format=%s "$head")" ]] ||
        fail "Use the Commitizen release commit subject as the PR title."
    release_base=$base
    if "$bootstrap"; then
        # An adoption preview may include the setup commits before the release.
        release_base=$(git rev-parse "$head^")
        git merge-base --is-ancestor "$base" "$release_base" ||
            fail "Prepare the first release on top of the current base."
        if git cat-file -e "$base:$changelog" 2>/dev/null; then
            git diff --quiet "$base" "$release_base" -- ":(literal)$changelog" ||
                fail "Preserve the existing changelog while adopting release governance."
            # Cargo consumers also run the release rehearsal against the actual PR base.
            if [[ -f Cargo.toml ]]; then
                bash "$scripts/check-release.sh" "$base" "$head" "$changelog"
            else
                fail "Adoption with an existing changelog requires the Cargo release rehearsal."
            fi
        else
            [[ -z "$(git tag --list)" ]] ||
                fail "A first-release adoption requires an untagged repository."
            git show "$release_base:$changelog" | cmp - "$scripts/../templates/changelog-preamble.md" ||
                fail "Use the canonical changelog preamble before the first release."
        fi
        if git log --format=%s "$base..$release_base" | grep '^chore(release): ' >/dev/null; then
            fail "A first-release adoption can contain only one release commit."
        fi
    fi
    bash "$scripts/check-release.sh" --governed "$release_base" "$head" "$changelog"
    exit
fi
if grep -q '^chore(release): ' <<< "$subjects"; then
    fail "A Commitizen release commit requires a dedicated release PR."
fi
if ! git diff --quiet "$base_of_changes" "$head" -- ":(literal)$changelog"; then
    if ! "$bootstrap" || git cat-file -e "$base_of_changes:$changelog" 2>/dev/null ||
        ! git show "$head:$changelog" | cmp - "$scripts/../templates/changelog-preamble.md"; then
        fail "Only a Commitizen release PR may change $changelog."
    fi
fi

while IFS= read -r field; do
    file=$(jq -er '.file | select(type == "string" and length > 0)' <<< "$field")
    pattern=$(jq -er '.pattern | select(type == "string" and length > 0)' <<< "$field")
    git cat-file -e "$head:$file" || fail "Missing protected version file $file."
    if ! git cat-file -e "$base_of_changes:$file" 2>/dev/null; then
        "$bootstrap" || fail "Missing protected base version file $file."
        continue
    fi
    old=$(git show "$base_of_changes:$file" | awk -v pattern="$pattern" '$0 ~ pattern')
    new=$(git show "$head:$file" | awk -v pattern="$pattern" '$0 ~ pattern')
    [[ "$old" == "$new" ]] || fail "Only a Commitizen release PR may change the version fields in $file."
done < <(jq -c '.[]' <<< "$fields")
printf 'Governance passed for %s against %s.\n' "$head" "$base"
