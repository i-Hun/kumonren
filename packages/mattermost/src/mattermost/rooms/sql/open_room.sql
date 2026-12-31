-- A channel that may be read now: shared chats are on and it is allowed.
-- Nothing written before both is answered.
select
  greatest(s.enabled_since_ms, r.allowed_since_ms) as since_ms,
  coalesce(r.team_id, '') as team_id,
  r.files,
  r.approval
from mattermost.room r
cross join mattermost.sharing s
where r.room_id = $1
  and r.present
  and r.allowed_since_ms is not null
  and s.enabled_since_ms is not null;
