-- The chat did not take a message: only those before it went.
update mattermost.post set sent_parts = $2, sending_part = 0
where post_id = $1 and surface = $3;
