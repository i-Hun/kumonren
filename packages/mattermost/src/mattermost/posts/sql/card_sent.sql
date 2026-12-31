-- The card that the person got last.
update mattermost.post set approval_id = $2, action_digest = $3
where post_id = $1 and surface = $4;
