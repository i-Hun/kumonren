-- Owner: packages/registry. Applied migrations are never edited; add a new file.
create schema registry;

-- One record: a skill, an MCP server or an agent profile. `scope` is its
-- owner and never changes. Every change of a record locks this row first.
create table registry.resource (
  scope text not null,
  kind text not null check (kind in ('skill', 'mcp_server', 'agent_profile')),
  name text not null,
  created_at timestamptz not null default clock_timestamp(),
  primary key (scope, kind, name)
);

-- `author` saved the text, `changed_by` made the last step. The database
-- itself checks that the digest belongs to the text.
create table registry.resource_version (
  scope text not null,
  kind text not null,
  name text not null,
  version integer not null check (version > 0),
  state text not null default 'draft'
    check (state in ('draft', 'in_review', 'published', 'rejected')),
  body text not null,
  sha256 text not null,
  author text not null,
  changed_by text not null,
  changed_at timestamptz not null default clock_timestamp(),
  primary key (scope, kind, name, version),
  foreign key (scope, kind, name) references registry.resource (scope, kind, name),
  constraint version_digest_matches_body
    check (sha256 = encode(sha256(convert_to(body, 'UTF8')), 'hex'))
);

create unique index version_one_draft
on registry.resource_version (scope, kind, name) where state = 'draft';

create unique index version_one_in_review
on registry.resource_version (scope, kind, name) where state = 'in_review';

-- Every move of every label. A label points where its last move says, so the
-- move and its record are one row, and a rollback is one more move.
create table registry.resource_label (
  scope text not null,
  kind text not null,
  name text not null,
  label text not null,
  move integer not null check (move > 0),
  version integer not null,
  moved_by text not null,
  moved_at timestamptz not null default clock_timestamp(),
  primary key (scope, kind, name, label, move),
  foreign key (scope, kind, name, version)
    references registry.resource_version (scope, kind, name, version)
);

-- A text changes only while it is a draft, and nothing is published past the
-- review.
create function registry.guard_version() returns trigger language plpgsql as $$
begin
  if tg_op = 'INSERT' then
    if new.state <> 'draft' then
      raise exception 'a version starts as a draft';
    end if;
    return new;
  end if;
  if row(new.scope, new.kind, new.name, new.version)
    is distinct from row(old.scope, old.kind, old.name, old.version) then
    raise exception 'a version keeps its key';
  end if;
  if old.state = 'draft' and new.state = 'draft' then
    return new;
  end if;
  if (old.state, new.state) not in (
    ('draft', 'in_review'), ('in_review', 'published'), ('in_review', 'rejected')
  ) then
    raise exception 'a version cannot go from % to %', old.state, new.state;
  end if;
  if row(new.body, new.sha256, new.author)
    is distinct from row(old.body, old.sha256, old.author) then
    raise exception 'only a draft changes its text';
  end if;
  return new;
end
$$;

create trigger version_is_guarded
before insert or update on registry.resource_version
for each row execute function registry.guard_version();

create function registry.guard_move() returns trigger language plpgsql as $$
begin
  if not exists (
    select 1 from registry.resource_version v
    where v.scope = new.scope and v.kind = new.kind and v.name = new.name
      and v.version = new.version and v.state = 'published'
  ) then
    raise exception 'a label points only at a published version';
  end if;
  return new;
end
$$;

create trigger move_is_guarded
before insert on registry.resource_label
for each row execute function registry.guard_move();

create function registry.refuse_change() returns trigger language plpgsql as $$
begin
  raise exception 'registry.% is append-only', tg_table_name;
end
$$;

create trigger version_is_never_removed
before delete or truncate on registry.resource_version
for each statement execute function registry.refuse_change();

create trigger label_is_append_only
before update or delete or truncate on registry.resource_label
for each statement execute function registry.refuse_change();
