-- Whether the conversation has this file.
select count(*) as found
from files.file
where session_id = $1 and file_id = $2;
