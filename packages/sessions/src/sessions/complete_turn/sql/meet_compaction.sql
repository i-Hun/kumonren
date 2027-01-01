-- A finished turn publishes its summary. That meets a person's request to
-- compact, unless an exchange it asked for is still outside. Undo can hide
-- the summary later, but must not bring the request back.
update sessions.session s set compact_sequence = null
from sessions.summary
join sessions.message cut on cut.session_id = summary.session_id and cut.sequence = summary.through_sequence
where summary.writer_id = $1 and s.session_id = summary.session_id
  and s.compact_sequence is not null and not exists (
    select 1 from sessions.message m
    left join sessions.turn t on m.session_id = t.session_id and m.sequence = t.message_sequence
    join sessions.message asked on asked.session_id = m.session_id and asked.sequence = s.compact_sequence
    where m.session_id = summary.session_id
      and (m.delivery = 'copied' or (t.state <> 'running' and t.undone_by is null))
      and coalesce(m.position, m.sequence) > coalesce(cut.position, cut.sequence)
      and coalesce(m.position, m.sequence) <= coalesce(asked.position, asked.sequence)
  );
