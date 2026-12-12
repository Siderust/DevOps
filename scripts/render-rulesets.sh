#!/usr/bin/env bash
# Produce reviewable settings. This command never changes GitHub.
set -euo pipefail

if (( $# != 5 )); then
    echo "Usage: $0 CHECKS_JSON STATUS_APP_ID ACTIONS_APP_ID MERGE_APP_ID RELEASE_TEAM_ID" >&2
    exit 2
fi
for id in "$2" "$3" "$4" "$5"; do
    [[ "$id" =~ ^[1-9][0-9]*$ ]] || exit 2
done
[[ "$2" != "$3" && "$2" != "$4" && "$3" != "$4" ]] || {
    echo "Use distinct status, Actions and merge App identities." >&2
    exit 2
}
checks=$(jq -ces 'if length == 1 then .[0] else error("Expected one array") end |
    select(type=="array" and length>0 and all(.[]; type=="string" and length>0 and .!="siderust/governance") and length==(unique|length))' "$1")
jq -n --argjson checks "$checks" --argjson status_app "$2" --argjson ci_app "$3" \
    --argjson merge_app "$4" --argjson tag_team "$5" -f "$(dirname "$0")/../governance/rulesets.jq"
