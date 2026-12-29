-- The message of the earliest turn that the command with this key removed.
select m.body,
       array(
         select c.body from sessions.message c
         where c.target_turn_id = t.turn_id and c.journal_key is not null
           and not c.turn_only and not c.automated
         order by coalesce(c.position, c.sequence)
       ) as corrections
from sessions.turn t
join sessions.message m on m.session_id = t.session_id and m.sequence = t.message_sequence
where t.session_id = $1 and t.undone_by = $2
order by coalesce(m.position, m.sequence)
limit 1;
