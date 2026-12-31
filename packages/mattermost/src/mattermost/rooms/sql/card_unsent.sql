-- The chat surely did not take the message: it is sent again later.
update mattermost.pending_card set sending = false
where session_id = $1 and turn_id = $2 and shown_at is null;
