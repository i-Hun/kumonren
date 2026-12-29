-- The failed rebuilds of one version of one skill. One that a review rejected
-- ends the attempts.
select coalesce(
    sum(case when report ->> 'error' = 'rejected' then 1000 else 1 end),
    0
  )::bigint as failed
from skill_hub.curator_run
where scope = $1 and kind = 'rebuild' and state = 'failed'
  and skills[1] = $2
  and changes -> 0 ->> 'before' = $3::text;
