-- Owner: packages/wiki. External items never enter authored pages or history.
create table wiki.source (
  id bigint generated always as identity primary key,
  scope text not null references wiki.switch on delete cascade check (scope like 'team/%'),
  server text not null,
  kind text not null check (kind in ('tracker', 'document', 'repository')),
  owner_id text not null,
  place text not null,
  minutes integer not null check (minutes between 5 and 1440),
  position_token text not null default '',
  lease bigint not null default 0,
  available_at timestamptz not null default clock_timestamp(),
  last_success timestamptz,
  failed boolean not null default false,
  unique (scope, server, kind)
);
create index source_due on wiki.source (available_at, id);

create table wiki.source_item (
  id bigint generated always as identity primary key,
  source_id bigint not null references wiki.source on delete cascade,
  item text not null,
  revision text not null,
  title text not null,
  body text not null,
  url text not null,
  unique (source_id, item)
);
create index source_items on wiki.source_item (source_id, id);
