-- Whether the object may be deleted soon. One that a backup may still need is
-- safe for another twelve hours, see list_dropped.sql.
select count(*) as found
from objects.stray
where name = $1
  and not (state = 'dropped' and since > clock_timestamp() - interval '12 hours');
