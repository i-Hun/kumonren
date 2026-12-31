-- Messages of a chat whose result was not delivered yet, the oldest first.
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
where surface = $1 and done_at is null and sequence is not null
order by created_at, post_id;
