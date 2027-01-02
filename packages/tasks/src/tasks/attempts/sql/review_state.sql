-- Count each turn once: the binding of a goal also names its latest cycle.
select t.review_stop, t.review_class,
  coalesce(t.change_operation, '') as change_operation, t.change_state,
  coalesce(t.change_standing, '') as change_standing, c.review_session, c.review_turn,
  c.verification_session, c.verification_turn,
  array(
    select turn_id from tasks.thread_run where task_id = t.task_id
    union select review_turn from tasks.claim where task_id = t.task_id and review_turn is not null
    union select verification_turn from tasks.claim where task_id = t.task_id and verification_turn is not null
    union select turn_id from tasks.cycle where task_id = t.task_id and turn_id is not null
  ) as turns,
  coalesce((select sum(judge_cost_micro) from tasks.cycle where task_id = t.task_id), 0)::bigint as judges
from tasks.task t
left join tasks.claim c on c.task_id = t.task_id and c.claim_no = t.claim_no
-- A stopped review is still read after a person took the card over.
where t.board_id = $1 and t.task_id = $2 and t.claim_no = $3
  and (t.agent_review or t.review_stop is not null);
