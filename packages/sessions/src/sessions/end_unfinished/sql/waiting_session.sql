-- A session with a queued message and no turn that runs.
select m.session_id
from sessions.message m
where m.delivery = 'next'
  and not exists (
    select 1 from sessions.turn active
    where active.session_id = m.session_id and active.state = 'running'
  )
  and not exists (
    select 1 from sessions.turn opened
    where opened.session_id = m.session_id and opened.message_sequence = m.sequence
  )
limit 1;
