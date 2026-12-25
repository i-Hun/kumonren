-- A new trigger. An empty text stands for none.
insert into triggers.trigger (
  id, person_id, team, name, prompt, conversation, cron, zone, next_at, next_wall
)
values (
  $1, $2, nullif($3, ''), $4, $5, nullif($6, ''), nullif($7, ''),
  nullif($8, ''), to_timestamp($9::bigint), $10
);
