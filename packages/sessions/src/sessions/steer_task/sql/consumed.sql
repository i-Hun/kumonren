select m.session_id, m.sequence from sessions.message m
join unnest($1::text[], $2::bigint[]) as sent(session_id, sequence)
  on sent.session_id = m.session_id and sent.sequence = m.sequence
where m.journal_key is not null and m.request_key like 'task-comment/%';
