-- Owner: packages/installation. Applied migrations are never edited; add a new file.

-- What the one person of a personal installation set in the web UI, by the names
-- of the environment. A secret is sealed with the secret of the vault.
create schema installation;

create table installation.setting (
  name text primary key,
  value text not null,
  sealed boolean not null
);

-- One row. `revision` counts the saves; `applied` is the one that the hub read
-- when it started last.
create table installation.state (
  only_row boolean primary key default true check (only_row),
  revision bigint not null default 0,
  applied bigint not null default 0,
  -- The newest release that the hub has seen.
  latest text not null default ''
);

insert into installation.state default values;
