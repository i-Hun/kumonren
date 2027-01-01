-- A terminal turn cannot admit further work, but a previously admitted
-- command can still launch its worker. An erased turn has no admissions left.
with due as (
  select
    m.turn_id,
    m.sandbox_name,
    m.mailbox_path,
    statement_timestamp() - t.finished_at as over_for
  from sessions.script_mailbox m
  left join sessions.turn t on t.turn_id = m.turn_id
  where m.next_attempt_at <= statement_timestamp()
    and t.state is distinct from 'running'
    and not exists (
      select 1 from sessions.sandbox_operation o
      where o.turn_id = m.turn_id and o.finished_at is null
    )
  order by m.next_attempt_at, m.turn_id, m.sandbox_name, m.mailbox_path
  limit 8
  for update of m skip locked
)
-- Rotate the batch before contacting the launcher. If the hub disappears,
-- the same identities become due again without holding up later ones. The pause
-- is as long as the turn is over, so each is about twice the last one: a
-- stopped sandbox may stay so for days. An erased turn has no such time and
-- waits an hour.
update sessions.script_mailbox m
set next_attempt_at = statement_timestamp()
  + greatest(interval '2 seconds', least(interval '1 hour', due.over_for))
from due
where (m.turn_id, m.sandbox_name, m.mailbox_path)
  = (due.turn_id, due.sandbox_name, due.mailbox_path)
returning m.turn_id, m.sandbox_name, m.mailbox_path;
