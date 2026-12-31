-- The card that the person got last.
update mattermost.post set approval_id = $2, action_digest = $3,
  sending_card = null, sending_digest = null
where post_id = $1 and surface = $4;
