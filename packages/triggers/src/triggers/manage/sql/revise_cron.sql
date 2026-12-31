-- Keep the trigger and its history. Lock it before refusing any waiting runs.
update triggers.trigger
set name = $3, prompt = $4, cron = $5, zone = $6,
  next_at = to_timestamp(nullif($7::bigint, 0)),
  next_wall = nullif($8::bigint, 0), paused = true,
  definition_version = definition_version + 1
where id = $1 and person_id = $2 and removed_at is null
  and definition_version is not null;
