-- The name of a file and of the object that holds its content.
select name, object
from files.file
where session_id = $1 and file_id = $2;
