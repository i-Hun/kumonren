-- A reply inherits the known parent's root. For a parent we have never
-- seen, fall back to that parent's id, not to the reply's own id.
with thread as (
  select coalesce(
    nullif($2::text, ''),
    (select root_id from mattermost.telegram_recent
     where room_id = $1 and post_id = nullif($4::text, '')::bigint
       and topic_id = $2 and written_ms >= $9::bigint
       and written_ms >= (extract(epoch from statement_timestamp()) * 1000)::bigint - 604800000),
    nullif($4, ''),
    $3::text
  ) as root_id
), kept as (
  insert into mattermost.telegram_recent (
    room_id, topic_id, root_id, post_id, parent_id, sender_id, author, body, written_ms
  )
  select $1, $2, thread.root_id, $3::text::bigint,
    coalesce(nullif($4::text, '')::bigint, 0), $5, $6, $7, $8::bigint
  from thread
  where $8 >= (extract(epoch from statement_timestamp()) * 1000)::bigint - 604800000
  on conflict (room_id, post_id) do nothing
  returning root_id
)
select coalesce(
    (select root_id from kept),
    (select root_id from mattermost.telegram_recent
     where room_id = $1 and post_id = $3::text::bigint and topic_id = $2),
    thread.root_id
  ) as root_id,
  exists(select 1 from kept) as kept
from thread;
