-- Match the continued turn, or prove the automated board opening. Read its
-- state and timing in the same snapshot (never adopt a human follow-up).
select t.turn_id, t.state, t.stop_requested_at is not null as stop_requested,
       t.failure_code, a.body as answer, a.private_draft,
       (t.claim_number > 0) is true as claimed,
       (t.finished_at >= $4::text::timestamptz) is true as late,
       requested.latest <> '' as continued
from unnest($1::text[], $2::text[], $3::text[]) with ordinality
  as requested(session_id, opening_key, latest, position)
left join lateral (
  select turn_id, state, stop_requested_at, failure_code, claim_number, finished_at
  from sessions.turn
  where requested.latest <> '' and turn_id = requested.latest
    and session_id = requested.session_id
  union all
  select opening.turn_id, opening.state, opening.stop_requested_at,
         opening.failure_code, opening.claim_number, opening.finished_at
  from sessions.turn opening
  where requested.latest = '' and (opening.session_id, opening.message_sequence) = (
    select m.session_id, m.sequence from sessions.message m
    where m.session_id = requested.session_id and m.sequence = 1
      and m.automated and m.request_key = requested.opening_key
  )
  limit 1
) t on true
left join sessions.answer a on a.turn_id = t.turn_id
order by requested.position;
