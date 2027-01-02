-- A fresh statement after the lock of the person, so it sees every rival.
select coalesce(sum(turns), 0)::bigint as working
from sessions.automated_at_work
where person = $1;
