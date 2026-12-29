-- Called under the registration lock. An empty delivery id asks for new work.
select d.delivery_id, d.turn_id, t.session_id, d.claim_number
from sessions.machine_call d
join sessions.machine_choice c on c.choice_id = d.choice_id
join sessions.turn t on t.turn_id = d.turn_id
where c.machine_id = $1 and d.deadline > clock_timestamp()
  and (($2::text = '' and not d.delivered) or d.delivery_id = $2)
  and t.state = 'running' and t.stop_requested_at is null
  and t.claim_number = d.claim_number and t.lease_expires_at > clock_timestamp()
  and not exists (select 1 from sessions.message m where m.target_turn_id = d.turn_id and m.automated)
order by d.deadline, d.delivery_id limit 1;
