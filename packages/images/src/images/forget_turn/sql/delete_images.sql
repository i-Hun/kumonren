-- Deletes the images of a turn and names the objects that nobody needs any more.
delete from images.image
where turn_id = $1
returning object;
