-- What a connector asks every few seconds. It locks no row.
select exists (
    select 1 from sessions.machine_choice c
    join sessions.machine_call d on d.choice_id = c.choice_id
    where c.machine_id = m.machine_id and not d.delivered and d.deadline > clock_timestamp()
  ) as waiting,
  m.seen_at is null or m.seen_at < clock_timestamp() - interval '1 minute' as unseen
from sessions.machine m where m.credential_hash = $1;
