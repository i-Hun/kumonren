-- A card is about to go into a thread. No row unless `$2` is still the card
-- that was read with the post.
update mattermost.post set sending_card = $3, sending_digest = $4
where post_id = $1 and surface = $5
  and coalesce(sending_card, approval_id, '') = $2
returning post_id;
