-- A card is about to go into a thread.
update mattermost.post set sending_card = $2, sending_digest = $3
where post_id = $1 and surface = $4;
