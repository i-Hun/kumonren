-- Owner: packages/rights. Applied migrations are never edited; add a new file.
create schema rights;

-- A team, or `company`: the whole installation. Records of other modules name
-- a scope as their owner, so a scope is never removed or renamed.
create table rights.scope (
  scope text primary key,
  created_by text not null,
  created_at timestamptz not null default clock_timestamp(),
  constraint scope_has_a_known_form
    check (scope = 'company' or scope ~ '^team/[a-z0-9-]{1,63}$')
);

insert into rights.scope (scope, created_by) values ('company', 'installation');

-- Every change of the role of one person in one scope. The last change
-- decides, so a change and its record are one row. No role means that the
-- person is out. The lead of `company` is an administrator; it has no members,
-- because everyone who is signed in belongs to it.
create table rights.role_change (
  scope text not null references rights.scope (scope),
  person text not null,
  change integer not null check (change > 0),
  role text,
  changed_by text not null,
  changed_at timestamptz not null default clock_timestamp(),
  primary key (scope, person, change),
  constraint role_is_known check (role in ('member', 'lead')),
  constraint company_has_no_members check (scope <> 'company' or role <> 'member')
);

create index role_change_by_person on rights.role_change (person);

create function rights.refuse_change() returns trigger language plpgsql as $$
begin
  raise exception 'rights.% is append-only', tg_table_name;
end
$$;

create trigger scope_is_append_only
before update or delete or truncate on rights.scope
for each statement execute function rights.refuse_change();

create trigger role_change_is_append_only
before update or delete or truncate on rights.role_change
for each statement execute function rights.refuse_change();
