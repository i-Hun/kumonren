-- The chat did not take the card.
update mattermost.post set sending_card = null, sending_digest = null
where post_id = $1 and surface = $2 and sending_card = $3;
