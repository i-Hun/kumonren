-- The done exchanges of a session between two messages, both left out: only the
-- unsummarized suffix of the working copy, never drafts or queued text.
select m.sequence, m.body as question, a.body as answer,
       array(
         select c.body from sessions.message c
         where c.target_turn_id = previous.turn_id and c.journal_key is not null
         order by c.sequence
       ) as corrections
from sessions.turn previous
join sessions.message m on m.session_id = previous.session_id and m.sequence = previous.message_sequence
join sessions.answer a on a.turn_id = previous.turn_id
where previous.session_id = $1 and previous.state = 'done'
  and previous.message_sequence > $2 and previous.message_sequence < $3
order by previous.message_sequence;
