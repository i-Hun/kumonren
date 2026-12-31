-- Keeps the card of a conversation, only while its channel still asks for a yes.
insert into mattermost.pending_card (
  session_id, room_id, turn_id, team_id, title, description
)
select $1, r.room_id, $3, $4, $5, $6
from mattermost.room r
cross join mattermost.sharing s
where r.room_id = $2
  and r.present
  and r.allowed_since_ms is not null
  and r.approval
  and s.enabled_since_ms is not null
on conflict (session_id) do update set
  room_id = excluded.room_id, turn_id = excluded.turn_id,
  team_id = excluded.team_id, title = excluded.title,
  description = excluded.description, made_at = excluded.made_at,
  sending = false, shown_at = null
returning session_id;
