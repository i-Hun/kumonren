-- Team cards that came to wait for a person within the last day, and who
-- started the attempt. A person who stopped a run knows of it.
select t.task_id, t.board_id, t.title, t.status, r.starter,
  (extract(epoch from t.waiting_since) * 1000000)::bigint as since
from tasks.task t
join tasks.thread_run r on r.task_id = t.task_id and r.claim_no = t.claim_no
where t.board_id like 'team/%'
  and t.waiting_since > clock_timestamp() - interval '1 day'
  and (
    (t.status = 'blocked' and t.block_code is distinct from 'run_stopped'
      and t.block_reason is distinct from 'transient')
    -- A project speaks for the results of its parts.
    or (t.status = 'review' and (not t.agent_review or t.review_stop is not null)
      and not exists (select 1 from tasks.plan_card p
        where p.task_id = t.task_id and p.project_id <> t.task_id))
  )
order by t.waiting_since;
