-- The next notice of a key, about a card of a board. The number is taken as for
-- a turn, in `add_notice.sql`.
with counted as (
  update webhooks.address
  set last_number = last_number + 1
  where key_id = $1 and url is not null
  returning key_id, last_number
)
insert into webhooks.notice (key_id, number, team, task_id, revision, state)
select key_id, last_number, $2, $3, $4, $5
from counted
returning number;
