-- Those that can still start: not removed, with a time to come.
select count(*) as count
from triggers.trigger
where person_id = $1 and removed_at is null and next_at is not null;
