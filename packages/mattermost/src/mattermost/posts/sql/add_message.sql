-- A post that became a message and waits for its result.
insert into mattermost.post
  (post_id, channel_id, mattermost_user_id, person_id, session_id, sequence)
values ($1, $2, $3, $4, $5, $6)
on conflict (post_id) do nothing;
