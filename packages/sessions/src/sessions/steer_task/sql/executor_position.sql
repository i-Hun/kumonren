-- A continuation must not inherit a person's later exchange. Check under the
-- session lock, before appending anything, including when the other turn ended.
select coalesce(t.waiting_until > clock_timestamp(), false) as waiting,
  not exists (
    select 1 from sessions.turn later
    where later.session_id = t.session_id and later.message_sequence > t.message_sequence
  ) as latest,
  case when m.request_key = t.turn_id then m.body else '' end as continuation
from sessions.turn t
join sessions.message m on m.session_id = t.session_id and m.sequence = t.message_sequence
where t.session_id = $1 and t.turn_id = $2 and m.automated;
