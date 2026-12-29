-- The objects whose record went away in the last twelve hours. An older one may
-- be deleted at any moment.
select name
from objects.stray
where state = 'dropped' and since > clock_timestamp() - interval '12 hours'
order by name;
