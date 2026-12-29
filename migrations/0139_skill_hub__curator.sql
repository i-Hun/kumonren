-- Owner: packages/skill_hub. The curator of skills. Skill text stays
-- in the registry; these tables only say what the curator does with it.

-- A log of who archived or restored a skill. The last row decides.
create table skill_hub.archive (
  scope text not null,
  name text not null,
  change bigint not null check (change > 0),
  archived boolean not null,
  run_id text,
  changed_by text not null,
  changed_at timestamptz not null default clock_timestamp(),
  primary key (scope, name, change)
);

create trigger archive_is_append_only
before update or truncate on skill_hub.archive
for each statement execute function skill_hub.refuse_change();

create table skill_hub.skill_use (
  scope text not null,
  name text not null,
  last_used_at timestamptz not null default clock_timestamp(),
  uses bigint not null default 1,
  primary key (scope, name)
);

-- Skills that are never rebuilt, merged or archived.
create table skill_hub.curator_exclusion (
  scope text not null,
  name text not null,
  excluded_by text not null,
  excluded_at timestamptz not null default clock_timestamp(),
  primary key (scope, name)
);

-- `owner` is `installation`, `person/<id>` or a team scope. A null field is not
-- set by this owner.
create table skill_hub.curator_setting (
  owner text primary key,
  curation boolean,
  merging boolean,
  rebuild boolean,
  limit_bytes integer,
  target_bytes integer,
  every_hours integer,
  stale_days integer,
  archive_days integer,
  model text,
  changed_by text not null,
  changed_at timestamptz not null default clock_timestamp()
);

create table skill_hub.curator_run (
  id text primary key,
  scope text not null,
  kind text not null check (kind in ('rebuild', 'merge', 'archive')),
  skills text[] not null,
  state text not null
    check (state in ('running', 'done', 'proposed', 'failed', 'undone')),
  report jsonb not null,
  changes jsonb not null,
  model text not null,
  started_at timestamptz not null default clock_timestamp(),
  finished_at timestamptz,
  undone_at timestamptz
);

-- One rebuild of a skill at a time, also while its proposal waits for review.
create unique index curator_one_rebuild
  on skill_hub.curator_run (scope, (skills[1]))
  where kind = 'rebuild' and state in ('running', 'proposed');

create index curator_run_of_scope
  on skill_hub.curator_run (scope, started_at desc);
