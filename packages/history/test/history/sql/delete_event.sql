-- Tries to delete a stored event.
delete from history.event where turn_id = $1;
