-- Owner: packages/files. Applied migrations are never edited; add a new file.
-- The content of a file leaves the database for the bucket (ADR-0071). SQL cannot
-- take it there, so files from the one day before this are not carried over: this
-- stops instead of deleting them.
do $$
begin
  if exists (select from files.file) then
    raise exception 'files.file has files whose content is in the database. Download what you need, delete the rows and migrate again.';
  end if;
end
$$;

alter table files.file drop column content;
alter table files.file
  -- The name in the bucket.
  add column object text not null unique,
  add column bytes integer not null check (bytes between 1 and 10000000);
