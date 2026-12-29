-- Owner: packages/rights. Applied migrations are never edited; add a new file.

-- Whose conversation a session is. The person chooses its name, and another
-- person may choose the same one; `session_id` is what `sessions` stores.
create table rights.session (
  session_id text primary key,
  person text not null,
  name text not null,
  created_at timestamptz not null default clock_timestamp(),
  constraint session_name_once_per_person unique (person, name)
);

create trigger session_is_append_only
before update or delete or truncate on rights.session
for each statement execute function rights.refuse_change();
