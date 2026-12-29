-- A turn goes on, or a message waits for its turn.
select exists (
  select 1 from sessions.turn t where t.session_id = $1 and t.state = 'running'
) or exists (
  select 1 from sessions.message m
  where m.session_id = $1 and m.delivery = 'next'
    and not exists (
      select 1 from sessions.turn t
      where t.session_id = m.session_id and t.message_sequence = m.sequence
    )
) as busy;
