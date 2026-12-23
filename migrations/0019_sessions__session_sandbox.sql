-- Owner: packages/sessions. A session gets the name of its sandbox with its
-- first message and keeps it. The default is for a hub that does not yet
-- write the column.
alter table sessions.session
  add column sandbox_name text not null default 'local'
    check (sandbox_name <> '');

-- A person of a company may already have a session of an installation without
-- sandboxes. It must not move into the sandbox of the local user.
update sessions.session s
set sandbox_name = r.person
from rights.session r
where r.session_id = s.session_id and r.person <> 'local';
