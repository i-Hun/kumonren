-- Owner: packages/people. Applied migrations are never edited; add a new file.
-- When the person was let in. Null, and not disabled: they asked to come in, and
-- wait for an administrator. Everybody who is here already was let in.
alter table people.person add column admitted_at timestamptz;

update people.person set admitted_at = created_at;

alter table people.person
  add constraint local_user_is_always_admitted check (id <> 'local' or admitted_at is not null);
