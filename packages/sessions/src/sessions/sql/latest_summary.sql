-- The active writer sees its own progress, later turns only committed work.
select s.through_sequence, s.body
from sessions.turn active
join sessions.summary s on s.session_id = active.session_id
join sessions.turn writer on writer.turn_id = s.writer_id
where active.turn_id = $1
  and (writer.turn_id = active.turn_id or
       (writer.state = 'done' and writer.message_sequence < active.message_sequence))
order by s.through_sequence desc
limit 1;
