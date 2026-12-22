-- The oldest waiting turn, locked for the claiming engine.
select
  t.turn_id,
  t.session_id,
  t.state,
  t.claim_key,
  t.failure_code,
  m.body as question,
  a.body as answer,
  a.private_draft
from sessions.turn t
join sessions.message m
  on m.session_id = t.session_id and m.sequence = t.message_sequence
left join sessions.answer a on a.turn_id = t.turn_id
where t.state = 'running' and t.claim_key is null
order by t.created_at, t.turn_id
limit 1
for update of t skip locked;
