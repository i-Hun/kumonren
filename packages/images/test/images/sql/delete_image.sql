-- Tries to delete an image of a turn.
delete from images.image where turn_id = $1;
