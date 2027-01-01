-- As if the connector had asked last two minutes earlier.
update sessions.machine set seen_at = seen_at - interval '2 minutes'
where machine_id = $1;
