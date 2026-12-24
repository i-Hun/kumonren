-- Tries to change an image of a turn.
update images.image set media_type = 'image/png' where turn_id = $1;
