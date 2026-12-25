-- A repeat changes nothing and still finds it.
update triggers.trigger
set removed_at = coalesce(removed_at, now()), next_at = null
where id = $1 and person_id = $2;
