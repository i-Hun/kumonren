-- Do not let another delivery of the original revive the deleted request.
with removed as (
  delete from mattermost.pushed_mention
  where request_id = $1 and not telegram
  returning request_id, room_id, sender_id
)
insert into mattermost.post (post_id, channel_id, mattermost_user_id, surface, done_at)
select request_id, room_id, sender_id, 'slack', clock_timestamp() from removed
on conflict (surface, post_id) do nothing;
