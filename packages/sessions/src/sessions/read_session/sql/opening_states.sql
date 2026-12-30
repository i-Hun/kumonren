-- Only the specified inbox openings, without their messages or answers.
select m.session_id, m.sequence, t.turn_id,
  case
    when t.state is null and m.delivery = 'cancelled' then 'stopped'
    when t.state is null then 'queued'
    when t.state = 'running' and t.stop_requested_at is not null then 'stopping'
    when t.state = 'running' and t.waiting_until > clock_timestamp() then 'waiting'
    else coalesce(t.state, 'queued')
  end as state
from unnest($1::text[], $2::bigint[]) as receipt(session_id, sequence)
join sessions.message m on m.session_id = receipt.session_id and m.sequence = receipt.sequence
left join sessions.turn t
  on t.session_id = m.session_id and t.message_sequence = m.sequence
where m.automated;
