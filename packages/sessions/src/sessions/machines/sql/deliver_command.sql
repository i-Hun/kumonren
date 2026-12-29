-- Recheck the clock and the choice after acquiring the turn locks.
update sessions.machine_call d set delivered = true,
  deadline = clock_timestamp() + interval '120 seconds'
from sessions.machine_choice c
join sessions.machine m on m.machine_id = c.machine_id
where d.delivery_id = $1 and not d.delivered and d.deadline > clock_timestamp()
  and d.choice_id = c.choice_id and c.machine_id = $2
returning d.command, d.turn_id, d.call_id, c.session_id, m.person_id;
