update triggers.trigger
set paused = true
where id = $1 and person_id = $2 and removed_at is null;
