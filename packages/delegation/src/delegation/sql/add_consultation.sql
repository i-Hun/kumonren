insert into delegation.consultation (turn_id, request_id, digest, deadline, target)
values ($1, $2, $3, clock_timestamp() + $4::int * interval '1 second', $5::text)
on conflict (request_id) do nothing;
