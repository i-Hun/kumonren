-- Lets the lease of an export run out.
update audit.turn_export
set next_at = now() - interval '1 second'
where turn_id = $1;
