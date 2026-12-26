-- The done exchanges of a session before a message, never drafts or queued
-- text. $2 is the last message that the summary covers: the answer of a covered
-- exchange is not read.
select m.sequence, m.body as question,
       case when m.sequence > $2 then a.body else '' end as answer,
       array(
         select c.body from sessions.message c
         where c.target_turn_id = previous.turn_id and c.journal_key is not null
         order by c.sequence
       ) as corrections
from sessions.turn previous
join sessions.message m on m.session_id = previous.session_id and m.sequence = previous.message_sequence
join sessions.answer a on a.turn_id = previous.turn_id
where previous.session_id = $1 and previous.state = 'done'
  and previous.message_sequence < $3
order by previous.message_sequence;
