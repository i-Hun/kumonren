-- The card of this turn is about to be shown to its sender.
update mattermost.pending_card set shown = true
where session_id = $1 and turn_id = $2
returning title, description;
