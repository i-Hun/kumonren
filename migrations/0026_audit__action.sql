-- Owner: packages/audit. Applied migrations are never edited; add a new file.

-- Who did what, to what, with which outcome. It holds codes, never free text.
create table audit.action (
  id bigint generated always as identity primary key,
  created_at timestamptz not null default clock_timestamp(),
  actor text not null check (
    actor ~ '^(engine|installation|anonymous|person/[A-Za-z0-9_.:/-]{1,128})$'
  ),
  on_behalf_of text check (on_behalf_of ~ '^[A-Za-z0-9_.:/-]{1,128}$'),
  name text not null check (name ~ '^[A-Za-z0-9_.:/-]{1,128}$'),
  target text not null check (target ~ '^[A-Za-z0-9_.:/-]{1,128}$'),
  outcome text not null check (
    outcome in ('allowed', 'denied', 'done', 'unconfirmed')
  ),
  facts jsonb not null check (jsonb_typeof(facts) = 'object')
);

create function audit.refuse_action_change() returns trigger
language plpgsql as $$
begin
  raise exception 'audit.action is append-only';
end
$$;

create trigger action_is_append_only
before update or delete or truncate on audit.action
for each statement execute function audit.refuse_action_change();
