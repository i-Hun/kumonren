-- A channel is read no more.
update mattermost.room
set allowed_since_ms = null, team_id = null, files = false, approval = false
where room_id = $1 and present
returning room_id;
