-- Goes on from the next time after now: what passed while paused does not start.
update triggers.trigger
set paused = false, next_at = to_timestamp($3::bigint), next_wall = $4
where id = $1 and person_id = $2 and removed_at is null and next_at is not null;
