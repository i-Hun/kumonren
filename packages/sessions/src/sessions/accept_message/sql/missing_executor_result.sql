-- A pre-upgrade part has no reserved id. Only its automated opening counts.
select p.session_id
from unnest($2::text[], $3::text[], $4::boolean[], $5::text[])
  as p(session_id, request_key, expired, attempt)
where (p.expired or exists (
  select 1 from sessions.turn t
  join sessions.message m on m.session_id = t.session_id and m.sequence = t.message_sequence
  where t.session_id = p.session_id and m.automated and t.state <> 'running'
    and (t.turn_id = p.attempt or (p.attempt = '' and t.message_sequence = 1))
)) and not exists (
  select 1 from sessions.message m
  where m.target_turn_id = $1 and m.turn_only and m.request_key = p.request_key
)
limit 1;
