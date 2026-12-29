-- Deletes a file of a card and its copies in conversations. The copies stay
-- while another card has the file.
delete from files.file f
where f.file_id = $2
  and exists (
    select 1 from files.file own where own.session_id = $1 and own.file_id = $2
  )
  and (
    f.session_id = $1
    or not exists (
      select 1 from files.file other
      where other.file_id = $2 and other.session_id <> $1
        and other.session_id like 'card/%'
    )
  )
returning f.session_id, f.object;
