-- The files of these conversations. Names the objects that nobody needs any more.
delete from files.file
where session_id = any($1::text[])
returning object;
