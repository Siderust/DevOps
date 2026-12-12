#!/usr/bin/env bash
# Read effective repository settings. No administrative writes.
set -euo pipefail
if (( $# != 1 )) || [[ ! "$1" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]]; then
    echo "Usage: $0 OWNER/REPOSITORY" >&2
    exit 2
fi
repo=$1
gh api "repos/$repo" --jq '{visibility,default_branch,allow_merge_commit,allow_squash_merge,allow_rebase_merge}'
gh api "repos/$repo/rulesets?includes_parents=true" --paginate --jq '.[] | {id,name,target,enforcement,source_type,source}'
gh api "repos/$repo/rules/branches/main" --jq '.[] | {type,parameters,ruleset_id}'
gh api "repos/$repo/environments" --jq '.environments[] | {name,protection_rules,deployment_branch_policy}'
