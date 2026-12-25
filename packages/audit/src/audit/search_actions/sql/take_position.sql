-- Leases the position for a minute. No row: another hub has it.
update audit.forwarding
set next_at = now() + interval '1 minute'
where only_row and next_at <= now()
returning sent;
