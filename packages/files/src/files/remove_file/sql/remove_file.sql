-- Deletes a file and names the object that nobody needs any more.
delete from files.file
where session_id = $1 and file_id = $2
returning object;
