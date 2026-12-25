-- Owner: packages/directory. Applied migrations are never edited; add a new file.
create schema directory;

-- A person as the company directory describes them (SCIM). A removed one stays:
-- it remembers who they are when the directory names them again.
create table directory.entry (
  id text primary key check (id ~ '^[0-9a-f]{32}$'),
  user_name text not null,
  external_id text,
  -- What the directory knows the person by: `external_id`, or else `user_name`.
  lookup text not null unique,
  -- What the sign-in provider calls them; null until it is known.
  subject text unique,
  name text not null,
  active boolean not null,
  removed boolean not null default false,
  -- The directory shut the person out, so it may let them in again.
  shut boolean not null default false,
  created_at timestamptz not null default clock_timestamp()
);

create unique index entry_user_name on directory.entry (lower(user_name))
where not removed;

create table directory.team_group (
  id text primary key check (id ~ '^[0-9a-f]{32}$'),
  name text not null,
  external_id text,
  created_at timestamptz not null default clock_timestamp()
);

create unique index team_group_name on directory.team_group (lower(name));

create table directory.membership (
  group_id text not null references directory.team_group (id) on delete cascade,
  entry_id text not null references directory.entry (id),
  primary key (group_id, entry_id)
);

create index membership_of_entry on directory.membership (entry_id);
