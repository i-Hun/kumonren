-- Messages of a chat whose result was not delivered yet, the oldest first.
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
where surface = $1 and done_at is null and sequence is not null
order by created_at, post_id;
