-- Tries to change a stored event.
update history.event set body = '{}' where turn_id = $1;
