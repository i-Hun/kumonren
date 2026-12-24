-- Deletes a file and its content.
delete from files.file
where session_id = $1 and file_id = $2
returning file_id;
