-- The files of a conversation, the oldest first.
select file_id, name, octet_length(content) as bytes, turn_id
from files.file
where session_id = $1
order by created_at, file_id;
