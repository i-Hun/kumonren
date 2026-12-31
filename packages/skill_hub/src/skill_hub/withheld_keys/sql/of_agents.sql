select key from skill_hub.withheld_key
where (scope, name) in (select * from unnest($1::text[], $2::text[]));
