-- The messages of a session with their turns and answers, in message order: all
-- of them, or with $2 above zero the one with this sequence. `$2` relies on the
-- unnamed statements of pgo, which are planned with its value.
select
  m.sequence,
  m.body as text,
  m.delivery,
  m.offered or m.request_key like 'task-comment/%' as offered,
  m.journal_key is not null as recorded,
  t.turn_id,
  t.state,
  t.stop_requested_at is not null as stop_requested,
  t.claim_key,
  coalesce(t.waiting_until > clock_timestamp(), false) as waiting,
  t.failure_code,
  coalesce(t.undone_by, target.undone_by) is not null as undone,
  a.body as answer,
  a.private_draft,
  m.copied_answer,
  m.copied_attachment,
  coalesce(nullif(reply.after_sequence, m.sequence), 0) as answer_at
from sessions.message m
left join sessions.turn t
  on t.session_id = m.session_id and t.message_sequence = m.sequence
left join sessions.turn target on target.turn_id = m.target_turn_id
left join sessions.answer a on a.turn_id = t.turn_id
left join sessions.delivered_reply reply
  on reply.session_id = m.session_id and reply.message_sequence = m.sequence
where m.session_id = $1 and not m.turn_only
  and ($2::bigint = 0 or m.sequence = $2)
order by coalesce(m.position, m.sequence);
