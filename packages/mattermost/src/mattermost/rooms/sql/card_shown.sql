-- The chat accepted the message that shows the card: it may be answered.
update mattermost.pending_card set shown_at = clock_timestamp()
where session_id = $1 and turn_id = $2 and sending;
