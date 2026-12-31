-- The messages of a channel that wait, the oldest first, up to the first one
-- that still takes parts.
select post_id, user_id, message, files, received_ms
from mattermost.delivered_post as post
where surface = $2
  and channel_id = $1
  and not exists (
    select 1 from mattermost.delivered_post as open
    where open.surface = post.surface
      and open.channel_id = post.channel_id
      and open.received_ms <= post.received_ms
      and open.settles_ms > (extract(epoch from clock_timestamp()) * 1000)::bigint
  )
order by received_ms;
