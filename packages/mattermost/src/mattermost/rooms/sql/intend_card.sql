-- The message that shows the card of this turn is about to be sent, once.
update mattermost.pending_card set sending = true
where session_id = $1 and turn_id = $2 and not sending
returning title, description;
