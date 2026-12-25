-- A message that Slack delivered. A repeated delivery, also of a message that
-- was handled, adds nothing. Its time is after everything that was read of its
-- channel, or a late delivery would never be read.
insert into mattermost.slack_post
  (post_id, channel_id, user_id, message, files, received_ms)
select $1, $2, $3, $4, $5,
  greatest(
    (extract(epoch from clock_timestamp()) * 1000)::bigint,
    coalesce(
      (select cursor_ms from mattermost.channel where channel_id = $2), 0) + 1,
    coalesce(
      (select max(received_ms) from mattermost.slack_post where channel_id = $2),
      0) + 1)
where not exists (select 1 from mattermost.post where post_id = $1)
on conflict (post_id) do nothing;
