-- The request starts with the executing turn, even when the lead pays.
-- Sequence numbers are local to each journal; only the clock spans both.
select kind, created_at::text as occurred
from audit.event
where kind in ('usage.sent', 'reply.text', 'usage.settled', 'usage.refused')
  and split_part(facts ->> 'request_id', '/', 1) = $1::text
  and split_part(facts ->> 'request_id', '/', 2) <> ''
  and created_at > $2::text::timestamptz
order by created_at desc limit 1;
