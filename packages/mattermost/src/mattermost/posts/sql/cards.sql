-- The cards shown to this account in this channel whose id starts so. A thread
-- `<channel>:<thread>` counts as its channel.
select
  post_id,
  channel_id,
  mattermost_user_id,
  coalesce(person_id, '') as person_id,
  coalesce(session_id, '') as session_id,
  coalesce(sequence, 0) as sequence,
  coalesce(sending_card, approval_id, '') as approval_id,
  coalesce(
    case when sending_card is null then action_digest else sending_digest end,
    '') as action_digest
from mattermost.post
where surface = $4
  and mattermost_user_id = $1
  and split_part(channel_id, ':', 1) = split_part($2, ':', 1)
  and coalesce(sending_card, approval_id) is not null
  and sequence is not null
  and starts_with(coalesce(sending_card, approval_id), $3);
