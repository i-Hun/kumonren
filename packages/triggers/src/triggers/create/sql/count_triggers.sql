-- Those that can still start, excluding the schedule being replaced, if any.
select count(*) as count
from triggers.trigger
where person_id = $1 and removed_at is null and id is distinct from nullif($2, '')
  and (next_at is not null or check_kind is not null);
