-- The card of a conversation waits no more.
delete from mattermost.pending_card where session_id = $1;
