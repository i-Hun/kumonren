-- The images of these turns. Names the objects that nobody needs any more.
delete from images.image
where turn_id = any($1::text[])
returning object;
