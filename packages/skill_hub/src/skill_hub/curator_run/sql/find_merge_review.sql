-- The target is the first change; metadata-only proposals have no version.
select state = 'failed' as stale, changes::text as changes
from skill_hub.curator_run
where scope = $1 and kind = 'merge'
  and (state = 'proposed' or (state = 'failed' and report ->> 'error' = $4))
  and changes -> 0 ->> 'skill' = $2
  and changes -> 0 -> 'after' = to_jsonb($3::bigint);
