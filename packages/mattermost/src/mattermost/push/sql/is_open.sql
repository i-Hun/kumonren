-- Whether a channel is read now, and whether its files are.
select r.files
from mattermost.room r
cross join mattermost.sharing s
where r.room_id = $1 and r.present
  and r.allowed_since_ms is not null and s.enabled_since_ms is not null;
