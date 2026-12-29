-- The files that a person gave to cards, and their copies in conversations. A
-- copy keeps the id, which no file of another person has.
delete from files.file
where file_id in (
  select file_id from files.file
  where person_id = $1 and session_id like 'card/%'
)
returning object;
