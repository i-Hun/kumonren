-- The card that the person got last. A thread keeps its intent, so a late hub
-- puts no older card back.
update mattermost.post
set approval_id = $2, action_digest = $3, failing_since = null
where post_id = $1 and surface = $4 and coalesce(sending_card, $2) = $2;
