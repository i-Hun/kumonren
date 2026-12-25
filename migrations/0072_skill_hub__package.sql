-- Owner: packages/skill_hub. Applied migrations are never edited; add a new file.

-- One import of an outside package: where it came from, what was left out and
-- which remote MCP servers it names. A row never changes.
create table skill_hub.package (
  id text primary key,
  scope text not null,
  kind text not null check (kind in ('git', 'archive')),
  url text not null,
  commit_id text not null,
  path text not null,
  sha256 text not null check (sha256 ~ '^[0-9a-f]{64}$'),
  left_out jsonb not null,
  servers jsonb not null,
  imported_by text not null,
  imported_at timestamptz not null default clock_timestamp()
);

create index package_by_scope on skill_hub.package (scope, imported_at);

-- The drafts that an import made. `sha256` is the text as imported; a draft
-- that people change later has another digest.
create table skill_hub.package_skill (
  scope text not null,
  name text not null,
  version integer not null,
  sha256 text not null check (sha256 ~ '^[0-9a-f]{64}$'),
  package_id text not null references skill_hub.package (id),
  primary key (scope, name, version)
);

create trigger package_is_append_only
before update or delete or truncate on skill_hub.package
for each statement execute function skill_hub.refuse_change();

create trigger package_skill_is_append_only
before update or delete or truncate on skill_hub.package_skill
for each statement execute function skill_hub.refuse_change();
