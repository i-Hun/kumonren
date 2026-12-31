select p.request_id, p.room_id, p.root_id, p.topic_id, p.reply_id,
  p.sender_id, p.body, p.written_ms, p.telegram, p.files
from mattermost.pushed_mention p
join mattermost.room r on r.room_id = p.room_id
cross join mattermost.sharing s
where r.present and s.enabled_since_ms <= p.written_ms
  and r.allowed_since_ms <= p.written_ms
  and p.written_ms >= (extract(epoch from statement_timestamp()) * 1000)::bigint - 86400000
order by p.written_ms, p.request_id;
