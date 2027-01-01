-- Conversations without a message or an answer for this many days. The newest
-- message rules out most of the others through one step in the index, so the
-- whole history is read only of those that are about to go.
select s.session_id
from sessions.session s
where s.created_at < clock_timestamp() - $1::int * interval '1 day'
  and not exists (
    select 1 from sessions.turn t
    where t.session_id = s.session_id and t.state = 'running'
  )
  and case
    when (
      select m.created_at from sessions.message m
      where m.session_id = s.session_id
      order by m.sequence desc limit 1
    ) >= clock_timestamp() - $1::int * interval '1 day' then false
    else greatest(
      s.created_at,
      (select max(m.created_at) from sessions.message m
        where m.session_id = s.session_id),
      (select max(t.finished_at) from sessions.turn t
        where t.session_id = s.session_id)
    ) < clock_timestamp() - $1::int * interval '1 day'
  end
order by s.session_id
limit $2;
