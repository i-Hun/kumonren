-- The channels of a chat that were read, and from when on each is asked for what was
-- written while nothing was delivered: from a minute before the last message
-- that was read, and never more than a day back.
select
  channel_id,
  coalesce(
    greatest(
      cursor_ms - 60000,
      (extract(epoch from clock_timestamp()) * 1000)::bigint - 86400000),
    0) as since_ms
from mattermost.channel c
where c.surface = $1
  and not exists (
    select from mattermost.room r
    where r.surface = c.surface and r.room_id = c.channel_id)
order by cursor_ms desc;
