-- A turn that did not succeed offers no card.
delete from mattermost.pending_card where session_id = $1 and turn_id = $2;
