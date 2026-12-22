-- Deletes one part.
delete from history.text_part where turn_id = $1 and number = $2;
