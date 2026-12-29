with recursive scope as (
  select p.room_id, p.topic_id, p.root_id, p.reply_id, p.parent_id,
    greatest(
      r.allowed_since_ms, s.enabled_since_ms,
      (extract(epoch from statement_timestamp()) * 1000)::bigint - 604800000
    ) as oldest_ms
  from mattermost.pushed_mention p
  join mattermost.room r on r.room_id = p.room_id
  cross join mattermost.sharing s
  where p.request_id = $1 and p.telegram and r.present
    and s.enabled_since_ms <= p.written_ms and r.allowed_since_ms <= p.written_ms
), ancestors(post_id, parent_id, sender_id, author, body, written_ms, depth) as (
  select h.post_id, h.parent_id, h.sender_id, h.author, h.body, h.written_ms, 1
  from scope s
  join mattermost.telegram_recent h on h.room_id = s.room_id
    and h.topic_id = s.topic_id and h.post_id = nullif(s.parent_id, '')::bigint
    and h.written_ms >= s.oldest_ms
  where s.topic_id = '' and h.post_id < s.reply_id::bigint
  union all
  select h.post_id, h.parent_id, h.sender_id, h.author, h.body, h.written_ms, a.depth + 1
  from ancestors a
  cross join scope s
  join mattermost.telegram_recent h on h.room_id = s.room_id
    and h.topic_id = s.topic_id and h.post_id = a.parent_id
    and h.written_ms >= s.oldest_ms
  where a.depth < 100 and h.post_id < a.post_id
), history as (
  select post_id, parent_id, sender_id, author, body, written_ms from ancestors
  union all
  select h.post_id, h.parent_id, h.sender_id, h.author, h.body, h.written_ms
  from scope s
  join mattermost.telegram_recent h on h.room_id = s.room_id
    and h.topic_id = s.topic_id and h.root_id = s.root_id
    and h.written_ms >= s.oldest_ms
  where s.topic_id <> '' and h.post_id < s.reply_id::bigint
)
select post_id::text as id, coalesce(nullif(parent_id, 0)::text, '') as parent,
  sender_id, author, body, written_ms
from history
order by written_ms, post_id;
