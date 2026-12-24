-- Adds a file. An empty turn means that the person attached it.
insert into files.file (session_id, file_id, person_id, turn_id, name, content)
values ($1, $2, $3, nullif($4::text, ''), $5, $6);
