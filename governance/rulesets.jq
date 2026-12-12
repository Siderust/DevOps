def scope($ref): {ref_name:{include:[$ref],exclude:[]}};
def ruleset($name; $target; $ref; $rules; $bypass):
  {name:$name, target:$target, enforcement:"active", conditions:scope($ref),
   rules:$rules, bypass_actors:$bypass};

{
  repository: {
    allow_merge_commit:true, allow_squash_merge:false, allow_rebase_merge:false,
    merge_commit_title:"PR_TITLE", merge_commit_message:"BLANK", delete_branch_on_merge:false
  },
  rulesets: [
    ruleset("Siderust protected main"; "branch"; "refs/heads/main";
      [
        {type:"deletion"},
        {type:"non_fast_forward"},
        {type:"pull_request", parameters:{
          allowed_merge_methods:["merge"],
          dismiss_stale_reviews_on_push:true,
          require_code_owner_review:true,
          require_last_push_approval:true,
          required_approving_review_count:1,
          required_review_thread_resolution:true
        }},
        {type:"required_status_checks", parameters:{
          strict_required_status_checks_policy:true,
          do_not_enforce_on_create:false,
          required_status_checks:(
            [{context:"siderust/governance", integration_id:$status_app}] +
            [$checks[] | {context:., integration_id:$ci_app}]
          )
        }}
      ]; []),
    ruleset("Siderust controlled merge actor"; "branch"; "refs/heads/main";
      [{type:"update"}];
      [{actor_id:$merge_app, actor_type:"Integration", bypass_mode:"pull_request"}]),
    ruleset("Siderust immutable tags"; "tag"; "~ALL";
      [{type:"update"},{type:"deletion"}]; []),
    ruleset("Siderust tag creation"; "tag"; "~ALL";
      [{type:"creation"}];
      [{actor_id:$tag_team, actor_type:"Team", bypass_mode:"always"}])
  ]
}
