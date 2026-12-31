-- The card that waits in a conversation. It waits for one hour. `shown_ms` is
-- -1 while the chat has not accepted the message that shows it.
select turn_id, team_id, title, description,
  coalesce((extract(epoch from shown_at) * 1000)::bigint, -1) as shown_ms,
  made_at < statement_timestamp() - interval '1 hour' as expired
from mattermost.pending_card
where session_id = $1;
