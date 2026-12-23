-- The permission to send. A repeat is refused by the decision, not here.
update usage.reservation
set state = 'sent', sent_at = clock_timestamp()
where request_id = $1;
