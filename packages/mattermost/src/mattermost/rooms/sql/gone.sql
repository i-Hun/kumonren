-- The bot is not a member of any other channel of this chat. Losing one forgets the yes.
update mattermost.room
set present = false, allowed_since_ms = null, team_id = null, files = false,
  approval = false
where surface = $2 and present and not (room_id = any($1::text[]))
returning room_id;
