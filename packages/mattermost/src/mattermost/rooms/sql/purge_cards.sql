-- No card waits in a channel that is read no more.
delete from mattermost.pending_card where $1 or room_id = any($2::text[]);
