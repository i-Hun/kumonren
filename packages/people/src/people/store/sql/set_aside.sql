-- Back to waiting: sessions, grants and keys stay, and are refused while they wait.
-- No row when they wait already, are shut out or unknown.
update people.person set admitted_at = null
where id = $1 and admitted_at is not null and disabled_at is null
returning id;
