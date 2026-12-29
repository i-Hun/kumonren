-- A turn that has not ended and is or will be in this sandbox, or a call of the
-- launcher that nobody has seen end.
select exists (
  select 1 from sessions.turn t
  join sessions.session s on s.session_id = t.session_id
  where t.state = 'running' and coalesce(t.sandbox_name, s.sandbox_name) = $1
) or exists (
  select 1 from sessions.sandbox_operation o
  where o.sandbox_name = $1 and o.finished_at is null
) as busy;
