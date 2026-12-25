-- As if the last requests of an owner had come a minute earlier.
update api_keys.owner_minute
set minute = minute - interval '1 minute'
where owner = $1;
