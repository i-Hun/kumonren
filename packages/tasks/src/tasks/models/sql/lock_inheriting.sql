-- Order a setting change against a concurrent claim or schedule. Take the
-- locks before looking at plans: a scheduler may still be inserting one.
select count(*) as locked from (
  select task_id from tasks.task
  where board_id = $1 and card_model is null and status not in ('done', 'cancelled')
  order by task_id for update
) as cards;
