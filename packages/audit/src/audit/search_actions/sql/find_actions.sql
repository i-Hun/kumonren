-- The newest entries first. An empty text filters nothing. The times are in
-- seconds since 1970, because squirrel has no timestamptz.
-- An entry is of a team by its target or its fact `board` or `team`, or else by
-- the conversations of the team: the targets given for them, and their turns.
with turns as (
  select turn_id
  from audit.event
  where kind = 'turn.opened' and facts ->> 'session_id' = any($8::text[])
)
select
  id,
  actor,
  coalesce(on_behalf_of, '') as on_behalf_of,
  name,
  target,
  outcome,
  facts,
  created_at at time zone 'utc' as created_at
from audit.action
where id < $1
  and ($2 = '' or actor = 'person/' || $2 or on_behalf_of = $2)
  and ($3 = '' or name = $3)
  and created_at >= to_timestamp($4)
  and created_at < to_timestamp($5)
  and (
    $6 = ''
    or target = $6
    or facts ->> 'board' = $6
    or facts ->> 'team' = $6
    or target = any($7::text[])
    or target in (select 'turn/' || turn_id from turns)
    or facts ->> 'turn_id' in (select turn_id from turns)
  )
order by id desc
limit $9;
