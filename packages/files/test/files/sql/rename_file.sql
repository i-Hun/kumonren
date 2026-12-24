-- Tries to change the files of a conversation.
update files.file set name = 'other' where session_id = $1;
