-- Owner: packages/triggers. Applied migrations are never edited; add a new file.

create schema triggers;

-- Work that starts without a person at that moment: once, or each time a cron
-- expression matches the wall clock of a zone. It starts as the person who made
-- it, and each start asks again whether they may.
create table triggers.trigger (
  id text primary key,
  person_id text not null,
  -- None for the own agent of the person.
  team text,
  name text not null,
  prompt text not null,
  -- The conversation that hears each run; none: each run begins its own.
  conversation text,
  cron text,
  zone text,
  -- None when nothing is left to start.
  next_at timestamptz,
  -- What `next_at` is on the wall clock of the zone, in seconds since 1970.
  next_wall bigint,
  paused boolean not null default false,
  -- A removed one stays for the history of its runs.
  removed_at timestamptz,
  created_at timestamptz not null default now(),
  check (num_nonnulls(cron, zone) in (0, 2))
);

create index trigger_of_person on triggers.trigger (person_id) where removed_at is null;
create index trigger_due on triggers.trigger (next_at) where removed_at is null and not paused;

-- One start. The key makes it happen once, however many hubs look.
create table triggers.run (
  trigger_id text not null references triggers.trigger (id),
  slot bigint not null,
  planned_at timestamptz not null,
  state text not null default 'due' check (state in ('due', 'sent', 'refused')),
  -- Why it was not sent, a fixed code.
  note text,
  conversation text,
  looked_at timestamptz,
  ended_at timestamptz,
  primary key (trigger_id, slot)
);

create index run_due on triggers.run (looked_at) where state = 'due';
create index run_ended on triggers.run (ended_at) where state <> 'due';
