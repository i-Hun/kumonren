-- An edit updates only posts we have already kept; an edit is not a mention.
with recent as (
  update mattermost.telegram_recent
  set body = $4
  where room_id = $1 and post_id = $2::text::bigint and sender_id = $3
), removed as (
  delete from mattermost.pushed_mention
  where telegram and request_id = $1 || '-' || $2 and sender_id = $3
    and not $6::boolean
  returning request_id, room_id, sender_id
), revised as (
  update mattermost.pushed_mention
  set body = $5
  where telegram and request_id = $1 || '-' || $2 and sender_id = $3
    and $6
)
insert into mattermost.post (post_id, channel_id, mattermost_user_id, surface, done_at)
select request_id, room_id, sender_id, 'telegram', clock_timestamp() from removed
on conflict (surface, post_id) do nothing;
