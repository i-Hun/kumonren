-- The chat did not take message `$2`: only those before it went. Nothing
-- changes once a later one is under way.
update mattermost.post
set sent_parts = greatest(sent_parts, $2 - 1), sending_part = 0
where post_id = $1 and surface = $3 and sending_part = $2;
