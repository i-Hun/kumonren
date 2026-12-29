-- Owner: packages/models. Durable state of model fallback. No message text, no
-- provider address or key: `quota` is a digest of them.

-- Sends the provider explicitly refused. A repeat passes over them.
create table models.refused_send (
  request_id text primary key,
  created_at timestamptz not null default clock_timestamp()
);

create table models.cooldown (
  quota text primary key,
  until_at timestamptz not null
);

-- A turn that waits for the earliest reset of its routes.
create table models.park (
  turn_id text primary key,
  until_at timestamptz not null,
  resumes integer not null
);

create table models.route_skip (
  request_id text not null,
  route text not null,
  -- The rank in the chain; 0 is the primary.
  position integer not null,
  reason text not null,
  until_at timestamptz,
  primary key (request_id, route)
);
