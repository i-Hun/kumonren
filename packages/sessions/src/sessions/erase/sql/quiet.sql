-- Conversations without a message or an answer for this many days.
select s.session_id
from sessions.session s
where not exists (
    select 1 from sessions.turn t
    where t.session_id = s.session_id and t.state = 'running'
  )
  and greatest(
    s.created_at,
    (select max(m.created_at) from sessions.message m
      where m.session_id = s.session_id),
    (select max(t.finished_at) from sessions.turn t
      where t.session_id = s.session_id)
  ) < clock_timestamp() - $1::int * interval '1 day'
order by s.session_id
limit $2;
