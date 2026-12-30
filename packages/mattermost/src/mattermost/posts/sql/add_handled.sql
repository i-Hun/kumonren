-- A post with nothing left to do. What the chat delivered of it is not needed now.
with forgotten as (delete from mattermost.delivered_post
  where post_id = $1 and surface = $4)
insert into mattermost.post (post_id, channel_id, mattermost_user_id, surface, done_at)
values ($1, $2, $3, $4, clock_timestamp())
on conflict (surface, post_id) do nothing;
