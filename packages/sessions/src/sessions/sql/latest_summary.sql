-- Where a turn stands in its session, and the newest summary that it may see:
-- the active writer sees its own progress, later turns only committed work.
select active.session_id, active.message_sequence, s.through_sequence, s.body
from sessions.turn active
left join lateral (
  select summary.through_sequence, summary.body
  from sessions.summary
  join sessions.turn writer on writer.turn_id = summary.writer_id
  where summary.session_id = active.session_id
    and (writer.turn_id = active.turn_id or
         (writer.state = 'done' and writer.message_sequence < active.message_sequence))
  order by summary.through_sequence desc
  limit 1
) s on true
where active.turn_id = $1;
