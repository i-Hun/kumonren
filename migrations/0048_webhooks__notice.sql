-- Owner: packages/webhooks. Applied migrations are never edited; add a new file.
create schema webhooks;

-- Where the program of a key hears of its turns. Without a URL it hears nothing.
create table webhooks.address (
  key_id text primary key,
  url text,
  -- The secret of the signatures is made from this and a secret of the hub, so
  -- the database alone signs nothing.
  salt text,
  -- Its row lock gives the notices of a key their order.
  last_number bigint not null default 0,
  -- Since when no notice has arrived, and until when none is tried.
  failing_since timestamptz,
  paused_until timestamptz,
  constraint address_is_whole check ((url is null) = (salt is null))
);

-- What a program is told: which turn, never what is in it.
create table webhooks.notice (
  key_id text not null references webhooks.address (key_id),
  number bigint not null check (number > 0),
  turn_id text not null,
  conversation text not null,
  state text not null check (state in ('done', 'failed', 'stopped', 'waiting')),
  created_at timestamptz not null default clock_timestamp(),
  delivered_at timestamptz,
  primary key (key_id, number)
);
