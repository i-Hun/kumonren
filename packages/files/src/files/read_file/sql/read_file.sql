-- One file of a conversation with its content.
select name, content
from files.file
where (session_id = $1 or true) and file_id = $2;
