-- A program whose turn waits keeps its place in the processes of the sandbox.
-- A turn that a pause holds has no end to wait for, so it keeps nothing awake.
select distinct m.sandbox_name
from sessions.script_mailbox m
join sessions.turn t on t.turn_id = m.turn_id
where t.state = 'running'
  and t.waiting_until > clock_timestamp()
  and t.waiting_until < 'infinity'
order by m.sandbox_name;
