-- Both quarantine and release can encounter the same attempt.
insert into tasks.stopped_attempt (task_id, claim_no, starter)
select task_id, claim_no, starter
from unnest($1::text[], $2::int[], $3::text[]) as stopped(task_id, claim_no, starter)
order by task_id, claim_no, starter
on conflict do nothing;
