#!/usr/bin/env bash
# Read candidate Git objects and PR metadata. Execute only approved base tooling.
set -euo pipefail
export LC_ALL=C

fail() { printf '%s\n' "$*" >&2; exit 1; }
if (( $# != 3 )); then
    echo "Usage: $0 PR_JSON POLICY_JSON DEFAULT_BRANCH" >&2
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
'

changelog=$(jq -er '.changelog | select(type == "string" and length > 0)' "$policy")
if [[ "$title" == 'chore(release): '* ]]; then
    [[ "$title" == "$(git show -s --format=%s "$head")" ]] ||
        fail "Use the Commitizen release commit subject as the PR title."
    bash "$scripts/check-release.sh" --governed "$base" "$head" "$changelog"
    exit
fi
if grep -q '^chore(release): ' <<< "$subjects"; then
    fail "A Commitizen release commit requires a dedicated release PR."
fi
git diff --quiet "$base_of_changes" "$head" -- ":(literal)$changelog" ||
    fail "Only a Commitizen release PR may change $changelog."

fields=$(jq -cer '.version_fields | select(type == "array")' "$policy")
while IFS= read -r field; do
    file=$(jq -er '.file | select(type == "string" and length > 0)' <<< "$field")
    pattern=$(jq -er '.pattern | select(type == "string" and length > 0)' <<< "$field")
    for revision in "$base_of_changes" "$head"; do
        git cat-file -e "$revision:$file" || fail "Missing protected version file $file."
    done
    old=$(git show "$base_of_changes:$file" | awk -v pattern="$pattern" '$0 ~ pattern')
    new=$(git show "$head:$file" | awk -v pattern="$pattern" '$0 ~ pattern')
    [[ "$old" == "$new" ]] || fail "Only a Commitizen release PR may change the version fields in $file."
done < <(jq -c '.[]' <<< "$fields")
printf 'Governance passed for %s against %s.\n' "$head" "$base"
