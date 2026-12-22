-- The permission to send. A repeat is refused by the decision, not here.
update usage.reservation
set state = 'sent'
where request_id = $1;
