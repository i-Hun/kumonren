-- Losing this membership forgets the yes, without changing other rooms.
update mattermost.room
set present = false, allowed_since_ms = null, team_id = null, files = false,
  approval = false
where room_id = $1 and present
returning room_id;
