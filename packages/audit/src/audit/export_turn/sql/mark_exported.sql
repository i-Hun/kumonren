-- The turn is never taken again.
update audit.turn_export
set exported = true
where turn_id = $1;
