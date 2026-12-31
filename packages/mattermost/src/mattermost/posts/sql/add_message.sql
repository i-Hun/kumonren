-- A post that became a message and waits for its result.
with forgotten as (delete from mattermost.delivered_post
  where post_id = $1 and surface = $7)
insert into mattermost.post
  (post_id, channel_id, mattermost_user_id, person_id, session_id, sequence, surface)
values ($1, $2, $3, $4, $5, $6, $7)
on conflict (surface, post_id) do nothing;
