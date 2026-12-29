-- How long each turn has taken: until its end, or until now while it is open.
select
  turn_id,
  greatest(floor(extract(epoch from
    coalesce(finished_at, clock_timestamp()) - created_at)), 0)::bigint as seconds
from sessions.turn
where turn_id = any($1::text[]);
