-- A policy change did not spend a rebuild attempt. Leave its id reusable.
delete from skill_hub.curator_run
where id = $1 and kind = 'rebuild' and state = 'running';