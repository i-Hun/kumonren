-- Every change of the access of one scope to one skill of another. The last
-- change decides, so a change and its record are one row. `scope` and `name`
-- are the record in the registry; its owner alone writes here.
create table skill_hub.access (
  scope text not null,
  name text not null,
  with_scope text not null check (with_scope <> scope),
  change integer not null check (change > 0),
  given boolean not null,
  changed_by text not null,
  changed_at timestamptz not null default clock_timestamp(),
  primary key (scope, name, with_scope, change)
);

create trigger access_is_append_only
before update or delete or truncate on skill_hub.access
for each statement execute function skill_hub.refuse_change();

-- Who may use what now: the last change decides.
create view skill_hub.shared as
select a.scope, a.name, a.with_scope
from skill_hub.access a
where a.given
  and not exists (
    select 1
    from skill_hub.access later
    where later.scope = a.scope and later.name = a.name
      and later.with_scope = a.with_scope and later.change > a.change
  );
