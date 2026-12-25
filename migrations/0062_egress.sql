-- Owner: packages/egress. Applied migrations are never edited; add a new file.

create schema egress;

-- The hosts that the sandboxes of a scope may reach: `team/<name>`, or
-- `company` for everyone without a list of their own. A scope without a row has
-- no list. What changed and who did it is in the action log.
create table egress.list (
  scope text primary key check (scope = 'company' or scope like 'team/_%'),
  hosts text[] not null,
  changed_at timestamptz not null default clock_timestamp()
);
