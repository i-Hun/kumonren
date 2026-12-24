-- Owner: packages/files. Applied migrations are never edited; add a new file.
create schema files;

-- The files of a conversation: those that its person attached and those that
-- its agent gave them. `file_id` is a digest of the turn, the name and the
-- content, so the same file comes in once however often it is sent.
create table files.file (
  session_id text not null,
  file_id text not null check (file_id ~ '^[0-9a-f]{32}$'),
  -- Whose limit the bytes count for.
  person_id text not null,
  -- The turn whose agent gave the file. Null for a file of the person.
  turn_id text,
  name text not null check (octet_length(name) between 1 and 200),
  content bytea not null check (octet_length(content) between 1 and 10000000),
  created_at timestamptz not null default clock_timestamp(),
  primary key (session_id, file_id)
);

-- Most large files are compressed already.
alter table files.file alter column content set storage external;

create index file_by_person on files.file (person_id);

create function files.refuse_change() returns trigger language plpgsql as $$
begin
  raise exception 'files.file changes only by removal';
end
$$;

create trigger file_never_changes
before update or truncate on files.file
for each statement execute function files.refuse_change();
