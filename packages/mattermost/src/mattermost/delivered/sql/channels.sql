-- The channels with a message that can be read. One whose first message still
-- takes parts is read later, with what follows it.
select
  channel_id,
  user_id,
  coalesce(max(received_ms), 0) as last_post_ms
from mattermost.delivered_post as post
where not exists (
  select 1 from mattermost.delivered_post as open
  where open.channel_id = post.channel_id
    and open.received_ms <= post.received_ms
    and open.settles_ms > (extract(epoch from clock_timestamp()) * 1000)::bigint
)
group by channel_id, user_id;
