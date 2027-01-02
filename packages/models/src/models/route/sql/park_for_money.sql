-- A sleep until the limits of a day start over at the latest. Money may be back
-- earlier, when another request cost less than it held, so the turn looks in
-- between, after pauses that grow as long as each look finds none.
with looks as (
  select coalesce((
    select least(resumes, cardinality($2::int[]) - 1) + 1 from models.park
    where turn_id = $1 and for_money
      and until_at > clock_timestamp() - interval '10 minutes'
  ), 1) as number
)
insert into models.park (turn_id, until_at, resumes, for_money)
select $1, least(
    clock_timestamp() + ($2::int[])[number] * interval '1 second',
    (date_trunc('day', clock_timestamp() at time zone 'UTC') + interval '1 day 1 second')
      at time zone 'UTC'
  ), number, true
from looks
on conflict (turn_id) do update
set until_at = excluded.until_at, resumes = excluded.resumes, for_money = true;
