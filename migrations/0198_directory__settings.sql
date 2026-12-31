-- Owner: packages/directory. What an administrator sets about the directory in
-- the web UI. The row stands in place of the settings of the environment.
create sequence directory.settings_revision;

create table directory.settings (
  only_row boolean primary key default true check (only_row),
  -- The claim of an ID token that holds what the directory knows a person by.
  claim text not null check (claim <> ''),
  -- `group=scope:role`, as in KUMONREN_SCIM_GROUPS.
  role_groups text[] not null,
  -- Only members of these may work here. Empty: everybody in the directory.
  allowed_groups text[] not null,
  -- New with every change, so that two people do not overwrite each other.
  revision integer not null default nextval('directory.settings_revision'),
  changed_at timestamptz not null default clock_timestamp()
);

-- Keys with which the directory comes, beside those of the environment. The key
-- itself was shown once and is not here.
create table directory.access_key (
  id text primary key check (id ~ '^[0-9a-f]{32}$'),
  digest text not null unique check (digest ~ '^[0-9a-f]{64}$'),
  created_at timestamptz not null default clock_timestamp()
);
