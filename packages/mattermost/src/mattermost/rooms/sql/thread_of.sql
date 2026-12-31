-- The thread of a shared conversation, and whether its sender still has a link.
select
  t.room_id,
  t.root_id,
  t.person_id,
  exists (
    select from mattermost.account a
    join mattermost.room r on r.surface = a.surface
    where a.person_id = t.person_id and r.room_id = t.room_id
  ) as linked
from mattermost.thread t
where t.session_id = $1;
