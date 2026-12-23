-- Owner: packages/sessions. A session gets the name of its sandbox with its
-- first message and keeps it. The default is for a hub that does not yet
-- write the column.
alter table sessions.session
  add column sandbox_name text not null default 'local'
    check (sandbox_name <> '');
