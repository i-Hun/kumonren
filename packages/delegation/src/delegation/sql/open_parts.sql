-- All open calls in the tree share the original turn's allowance for answers.
with recursive parts as (
  select p.task_id, p.initial_id
  from delegation.split s
  join delegation.part p on p.lead_turn_id = s.lead_turn_id and p.call_id = s.call_id
  where s.lead_turn_id = $1 and s.closed_at is null
  union
  select p.task_id, p.initial_id
  from parts parent
  left join lateral (
    select a.turn_id from delegation.attempt a
    where a.task_id = parent.task_id order by a.ordinal desc limit 1
  ) attempt on true
  join delegation.split s on s.lead_turn_id = coalesce(attempt.turn_id, parent.initial_id)
  join delegation.part p on p.lead_turn_id = s.lead_turn_id and p.call_id = s.call_id
  where s.closed_at is null
)
select count(*) as parts from parts;
