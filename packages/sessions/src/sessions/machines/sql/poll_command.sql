select coalesce(d.answer, '') as answer from sessions.machine_call d
join sessions.machine_choice c on c.choice_id = d.choice_id
join sessions.turn t on t.turn_id = d.turn_id
where d.delivery_id = $1 and (d.deadline > clock_timestamp() or d.answer is not null)
  and t.claim_number = d.claim_number and t.state = 'running'
  and t.stop_requested_at is null and t.lease_expires_at > clock_timestamp()
  and not exists (select 1 from sessions.message m where m.target_turn_id = d.turn_id and m.automated);
