#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export POLICY_FIXTURE=$tmp
export PATH="$tmp:$PATH"

cat > "$tmp/gh" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
[[ "$1 $2 $3 $4 $5" == 'api --hostname github.com -H X-GitHub-Api-Version: 2026-03-10' ]]
shift 5
base=orgs/Siderust/actions/policies
state=$POLICY_FIXTURE
case "$1" in
    --paginate)
        [[ "$2" == "$base?per_page=100&has_parents=true" ]]
        [[ ! -e "$state/denied" ]] || exit 1
        # First page models an unrelated inherited policy.
        jq -n '{policies:[{id:1,name:"Inherited",source_type:"Enterprise"}]}'
        jq -s '{policies:map({id,name,source,source_type})}' "$state"/policy-*.json
        ;;
    --method)
        echo "$2 $3" >> "$state/writes"
        case "$2" in
            POST)
                [[ "$3" == "$base" ]]
                id=$(( 10 + $(wc -l < "$state/writes") ))
                ;;
            PUT)
                id=${3##*/}
                [[ -f "$state/policy-$id.json" ]]
                ;;
            *) exit 99 ;;
        esac
        jq --argjson id "$id" '. + {id:$id,source:"Siderust",source_type:"Organization"}' > "$state/policy-$id.json"
        jq '{id,name,enforcement}' "$state/policy-$id.json"
        ;;
    "$base"/*) jq "$3" "$state/policy-${1##*/}.json" ;;
    repos/*/deployment-branch-policies)
        echo '{"total_count":1,"branch_policies":[{"name":"main","type":"branch"}]}'
        ;;
    repos/*/environments/*)
        [[ ! -e "$state/unsafe" ]] || exit 1
        echo '{"deployment_branch_policy":{"custom_branch_policies":true},"protection_rules":[{"type":"required_reviewers","prevent_self_review":true,"reviewers":[{}]}]}'
        ;;
    repos/*/rules/branches/main)
        echo '[{"type":"update"},{"type":"required_status_checks","parameters":{"strict_required_status_checks_policy":true,"required_status_checks":[{"context":"siderust/governance","integration_id":111}]}}]'
        ;;
    repos/Siderust/*)
        id=$(jq --arg repo "${1##*/}" '[.targets[].repositories[$repo] | select(. != null)][0]' "$state/manifest")
        jq -n --argjson id "$id" '{id:$id,visibility:"public",default_branch:"main",archived:false}'
        ;;
    *) exit 99 ;;
esac
MOCK
chmod +x "$tmp/gh"
cp "$root/governance/actions-policy.json" "$tmp/manifest"
echo '{"id":5,"name":"Unrelated","source":"Siderust","source_type":"Organization"}' > "$tmp/policy-5.json"
manage="$root/scripts/manage-actions-policy.sh"
expect_status() {
    local expected=$1 status=0
    shift
    "$@" >/dev/null 2>&1 || status=$?
    [[ "$status" == "$expected" ]]
}

expect_status 1 "$manage" --check
"$manage" --dry-run > "$tmp/plan"
jq -e '
    [.inventory[].id] == [1,5] and
    [.policies[].method] == ["POST","POST"] and
    all(.policies[];
        (.after.conditions.workflow_path.include | length == 1) and
        (.after.conditions.repository_id.repository_ids | length > 0) and
        .after.rules[0].parameters.allowed_events == ["pull_request","pull_request_target","push","workflow_dispatch"])
' "$tmp/plan" >/dev/null
test ! -e "$tmp/writes"

touch "$tmp/unsafe"
expect_status 2 "$manage" --apply "$tmp/plan"
test ! -e "$tmp/writes"
rm "$tmp/unsafe"

jq '.name = "Changed"' "$tmp/policy-5.json" > "$tmp/changed"
mv "$tmp/changed" "$tmp/policy-5.json"
expect_status 2 "$manage" --apply "$tmp/plan"
test ! -e "$tmp/writes"

"$manage" --dry-run > "$tmp/plan"
"$manage" --apply "$tmp/plan"
"$manage" --check
"$manage" --apply "$tmp/plan"
test "$(wc -l < "$tmp/writes")" -eq 2

jq '.enforcement = "disabled"' "$tmp/policy-11.json" > "$tmp/changed"
mv "$tmp/changed" "$tmp/policy-11.json"
"$manage" --dry-run > "$tmp/plan"
jq -e '.policies[0] | .method == "PUT" and .before.enforcement == "disabled"' "$tmp/plan" >/dev/null
"$manage" --apply "$tmp/plan"
test "$(tail -1 "$tmp/writes")" = 'PUT orgs/Siderust/actions/policies/11'

jq '.id = 13' "$tmp/policy-11.json" > "$tmp/policy-13.json"
expect_status 5 "$manage" --dry-run
test "$(wc -l < "$tmp/writes")" -eq 3
touch "$tmp/denied"
expect_status 1 "$manage" --dry-run
test "$(wc -l < "$tmp/writes")" -eq 3
