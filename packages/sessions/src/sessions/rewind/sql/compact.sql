-- Ask for a summary through the last finished exchange, unless one covers it.
update sessions.session s set compact_sequence = latest.message_sequence
from (
  select t.message_sequence, coalesce(m.position, m.sequence) as slot
  from sessions.turn t
  join sessions.message m on m.session_id = t.session_id and m.sequence = t.message_sequence
  where t.session_id = $1 and t.state = 'done' and t.undone_by is null
  order by slot desc
  limit 1
) latest
where s.session_id = $1 and not exists (
  select 1 from sessions.summary
  join sessions.message cut on cut.session_id = summary.session_id and cut.sequence = summary.through_sequence
  join sessions.turn covered on covered.session_id = summary.session_id
    and covered.message_sequence = summary.through_sequence and covered.undone_by is null
  join sessions.turn writer on writer.turn_id = summary.writer_id and writer.state = 'done'
  where summary.session_id = $1 and coalesce(cut.position, cut.sequence) >= latest.slot
)
returning s.session_id;
