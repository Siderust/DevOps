#!/usr/bin/env bash
set -euo pipefail

usage() {
    echo "Usage: $0 --check | --dry-run | --apply REVIEWED_PLAN" >&2
    exit 2
}

case "${1:-}" in
    --check|--dry-run) [[ $# == 1 ]] || usage ;;
    --apply) [[ $# == 2 ]] || usage ;;
    *) usage ;;
esac
mode=$1
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
manifest=$root/governance/actions-policy.json
api() {
    gh api --hostname github.com -H 'X-GitHub-Api-Version: 2026-03-10' "$@"
}
fail() {
    echo "$*" >&2
    exit 2
}

jq -e '
    (.organization | test("^[a-zA-Z0-9-]+$")) and
    (.targets | length > 0) and
    ([.targets[].workflow] | length == (unique | length)) and
    all(.targets[];
        (.workflow | test("^\\.github/workflows/[a-zA-Z0-9_-]+\\.ya?ml$")) and
        (.repositories | type == "object" and length > 0) and
        all(.repositories | to_entries[];
            (.key | test("^[a-zA-Z0-9_.-]+$")) and
            (.value | type == "number" and . > 0 and . == floor)) and
        ([.repositories[]] | length == (unique | length)))
' "$manifest" >/dev/null || fail "Invalid Actions policy manifest"

org=$(jq -r '.organization' "$manifest")
endpoint="orgs/$org/actions/policies"
policy_fields='{name,enforcement,conditions,rules}'

make_plan() {
    local pages inventory target path name desired matches id before method url
    pages=$(api --paginate "$endpoint?per_page=100&has_parents=true") || return
    inventory=$(jq -ces '
        if length == 0 or any(.[]; (.policies | type) != "array") then error("Invalid policy inventory")
        else [.[].policies[]] | sort_by(.id) end
    ' <<< "$pages") || return
    while IFS= read -r target; do
        path=$(jq -r '.workflow' <<< "$target")
        name="Siderust trusted governance: $path"
        desired=$(jq -c --arg name "$name" '{
            name: $name,
            enforcement: "active",
            conditions: {
                repository_id: {repository_ids: ([.repositories[]] | sort)},
                workflow_path: {include: [.workflow], exclude: []}
            },
            rules: [{type: "restrict_action_events", parameters: {
                allowed_events: ["pull_request", "pull_request_target", "push", "workflow_dispatch"]
            }}]
        }' <<< "$target")
        matches=$(jq -c --arg name "$name" '[.[] | select(.name == $name)]' <<< "$inventory")
        id=$(jq -r --arg org "$org" '
            if length == 0 then empty
            elif length == 1 and .[0].source_type == "Organization" and
                (.[0].source | ascii_downcase) == ($org | ascii_downcase) then .[0].id
            else error("Ambiguous or inherited managed policy name") end
        ' <<< "$matches") || return
        before=null
        method=POST
        url=$endpoint
        if [[ -n "$id" ]]; then
            [[ "$id" =~ ^[1-9][0-9]*$ ]] || return 2
            url="$endpoint/$id"
            before=$(api "$url" --jq "$policy_fields") || return
            # Refuse to replace added rules or broaden a structurally different policy.
            jq -e --arg name "$name" '
                .name == $name and (.conditions | keys == ["repository_id","workflow_path"]) and
                (.rules | length == 1 and .[0].type == "restrict_action_events")
            ' <<< "$before" >/dev/null || fail "Unexpected configuration at $url"
            method=PUT
        fi
        if jq -en --argjson before "$before" --argjson desired "$desired" '
            def normalized:
                .conditions.repository_id.repository_ids |= sort |
                .rules[].parameters.allowed_events |= sort;
            $before != null and ($before | normalized) == ($desired | normalized)
        ' >/dev/null; then
            method=none
        fi
        jq -cn --arg method "$method" --arg endpoint "$url" \
            --argjson before "$before" --argjson after "$desired" \
            '{method:$method,endpoint:$endpoint,before:$before,after:$after}'
    done < <(jq -c '.targets | sort_by(.workflow)[]' "$manifest")
    jq -cn --argjson inventory "$inventory" '{inventory:$inventory}'
}

read_plan() {
    local entries
    entries=$(make_plan) || return
    jq -sS '{inventory:last.inventory, policies:.[0:-1]}' <<< "$entries"
}

plan=$(read_plan)
case "$mode" in
    --dry-run) printf '%s\n' "$plan"; exit ;;
    --check)
        jq -e 'all(.policies[]; .method == "none")' <<< "$plan" >/dev/null || {
            jq -r '.policies[] | select(.method != "none") | "\(.method) \(.endpoint) — \(.after.name)"' <<< "$plan" >&2
            exit 1
        }
        ;;
    --apply)
        if jq -e 'all(.policies[]; .method == "none")' <<< "$plan" >/dev/null; then
            echo "Actions policies are up to date"
            exit
        fi
        [[ $(jq -S . "$2") == "$plan" ]] || fail "Live configuration changed; review a new dry run"
        while IFS=$'\t' read -r repo id; do
            info=$(api "repos/$org/$repo" --jq '{id,visibility,default_branch,archived}')
            jq -e --argjson id "$id" '. == {id:$id,visibility:"public",default_branch:"main",archived:false}' \
                <<< "$info" >/dev/null || fail "$repo does not match the reviewed repository identity"
            for env in governance-status governance-merge; do
                api "repos/$org/$repo/environments/$env" |
                    jq -e --arg env "$env" '
                        .deployment_branch_policy.custom_branch_policies == true and
                        ($env != "governance-merge" or any(.protection_rules[];
                            .type == "required_reviewers" and .prevent_self_review and (.reviewers | length > 0)))
                    ' >/dev/null ||
                    fail "$repo requires a restricted $env environment"
                api "repos/$org/$repo/environments/$env/deployment-branch-policies" |
                    jq -e '.total_count == 1 and (.branch_policies[0] | .name == "main" and .type == "branch")' >/dev/null ||
                    fail "$repo/$env must allow only the main branch"
            done
            api "repos/$org/$repo/rules/branches/main" |
                jq -e 'any(.[]; .type == "update") and any(.[]; .type == "required_status_checks" and
                    .parameters.strict_required_status_checks_policy and
                    any(.parameters.required_status_checks[]; .context == "siderust/governance" and .integration_id > 0))' \
                    >/dev/null || fail "$repo requires the protected integration rules"
        done < <(jq -r '.targets[].repositories | to_entries[] | [.key,.value] | @tsv' "$manifest")
        [[ $(read_plan) == "$plan" ]] || fail "Live configuration changed during preflight"
        while IFS= read -r change; do
            method=$(jq -r '.method' <<< "$change")
            url=$(jq -r '.endpoint' <<< "$change")
            jq '.after' <<< "$change" | api --method "$method" "$url" --input - --jq '{id,name,enforcement}'
        done < <(jq -c '.policies[] | select(.method != "none")' <<< "$plan")
        bash "${BASH_SOURCE[0]}" --check
        ;;
esac
