-- $2 and $3 are the positions of the summary cut and the current question.
-- Do not read the answers of exchanges that the summary already covers.
select m.sequence, coalesce(m.position, m.sequence) as slot, m.body as question,
       case when coalesce(m.position, m.sequence) > $2 then a.body else '' end as answer,
       array(
         select c.body from sessions.message c
         where c.target_turn_id = previous.turn_id and c.journal_key is not null
           and not c.turn_only
         order by coalesce(c.position, c.sequence)
       ) as corrections,
       false as copied_attachment
from sessions.turn previous
join sessions.message m on m.session_id = previous.session_id and m.sequence = previous.message_sequence
join sessions.answer a on a.turn_id = previous.turn_id
where previous.session_id = $1 and previous.state = 'done' and previous.undone_by is null
  and coalesce(m.position, m.sequence) < $3
union all
select m.sequence, coalesce(m.position, m.sequence) as slot, m.body as question,
       case when coalesce(m.position, m.sequence) > $2 then coalesce(m.copied_answer, '') else '' end as answer,
       array[]::text[] as corrections, m.copied_attachment
from sessions.message m
where m.session_id = $1 and m.delivery = 'copied' and coalesce(m.position, m.sequence) < $3
order by slot;
