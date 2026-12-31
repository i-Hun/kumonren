-- Owner: packages/sessions. What the person calls a machine, to know which one to
-- revoke. Empty for the registrations made before.
alter table sessions.machine add column name text not null default '';
