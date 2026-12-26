-- Everything of these conversations in one statement, so that the keys between
-- messages and turns are checked at its end. Names each turn and, if its own
-- sandbox was not removed yet, that sandbox.
with turns as (
  select turn_id from sessions.turn where session_id = any($1::text[])
),
answers as (
  delete from sessions.answer where turn_id in (select turn_id from turns)
),
claims as (
  delete from sessions.claim_request where turn_id in (select turn_id from turns)
),
operations as (
  delete from sessions.sandbox_operation
  where turn_id in (select turn_id from turns)
),
summaries as (
  delete from sessions.summary where session_id = any($1::text[])
),
messages as (
  delete from sessions.message where session_id = any($1::text[])
),
conversations as (
  delete from sessions.session where session_id = any($1::text[])
)
delete from sessions.turn
where session_id = any($1::text[])
returning turn_id, coalesce(
  case
    when sandbox_name = sessions.turn_sandbox(turn_id)
      and sandbox_removed_at is null
    then sandbox_name
  end,
  ''
) as disk;
