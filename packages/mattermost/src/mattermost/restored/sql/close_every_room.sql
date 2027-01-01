-- A channel that was closed after the backup must not be read again.
update mattermost.room
set allowed_since_ms = null, team_id = null, files = false, approval = false
where allowed_since_ms is not null;
