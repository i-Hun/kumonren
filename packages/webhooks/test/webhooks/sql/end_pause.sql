-- The pause of an address is over.
update webhooks.address
set paused_until = now()
where key_id = $1;
