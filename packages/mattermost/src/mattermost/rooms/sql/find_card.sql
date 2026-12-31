-- The card that waits in a conversation. It waits for one hour.
select turn_id, team_id, title, description, shown,
  made_at < statement_timestamp() - interval '1 hour' as expired
from mattermost.pending_card
where session_id = $1;
