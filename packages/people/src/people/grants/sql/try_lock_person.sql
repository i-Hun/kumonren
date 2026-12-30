-- The same person row as lock_person, without waiting behind a writer.
select id from people.person where id = $1 for update nowait;
