-- Never withdraw an opening or a correction already in the journal.
update sessions.message m
set delivery = 'cancelled', target_turn_id = null, offered = false
where m.session_id = any($1::text[]) and m.delivery in ('current', 'next')
  and m.journal_key is null and not exists (
    select 1 from sessions.turn t
    where t.session_id = m.session_id and t.message_sequence = m.sequence
  );
