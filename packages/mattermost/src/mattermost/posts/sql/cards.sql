-- The cards shown to this account in this channel whose id starts so.
select
  post_id,
  channel_id,
  mattermost_user_id,
  coalesce(person_id, '') as person_id,
  coalesce(session_id, '') as session_id,
  coalesce(sequence, 0) as sequence,
  approval_id,
  action_digest
from mattermost.post
where mattermost_user_id = $1
  and channel_id = $2
  and approval_id is not null
  and sequence is not null
  and starts_with(approval_id, $3);
