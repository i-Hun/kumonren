-- Owner: packages/jobs. Applied migrations are never edited; add a new file.
-- The tables of Oban, version 14, as its own migration creates them: a dump of
-- `Oban.Migration.up(prefix: "jobs", version: 14)`. The comment on the table
-- is that version, and a test compares it with the one Oban needs. Only
-- `job_key` is ours.
create schema jobs;

create type jobs.oban_job_state as enum (
  'available', 'suspended', 'scheduled', 'executing',
  'retryable', 'completed', 'discarded', 'cancelled'
);

create table jobs.oban_jobs (
  id bigserial primary key,
  state jobs.oban_job_state not null default 'available',
  queue text not null default 'default',
  worker text not null,
  args jsonb not null default '{}',
  errors jsonb[] not null default array[]::jsonb[],
  attempt integer not null default 0,
  max_attempts integer not null default 20,
  inserted_at timestamp not null default timezone('UTC', now()),
  scheduled_at timestamp not null default timezone('UTC', now()),
  attempted_at timestamp,
  completed_at timestamp,
  attempted_by text[],
  discarded_at timestamp,
  priority integer not null default 0,
  tags text[] default array[]::text[],
  meta jsonb default '{}',
  cancelled_at timestamp,
  constraint attempt_range check (attempt >= 0 and attempt <= max_attempts),
  constraint positive_max_attempts check (max_attempts > 0),
  constraint non_negative_priority check (priority >= 0),
  constraint queue_length check (char_length(queue) > 0 and char_length(queue) < 128),
  constraint worker_length check (char_length(worker) > 0 and char_length(worker) < 128)
);

comment on table jobs.oban_jobs is '14';

create unlogged table jobs.oban_peers (
  name text primary key,
  node text not null,
  started_at timestamp not null,
  expires_at timestamp not null
);

create index oban_jobs_args_index on jobs.oban_jobs using gin (args);
create index oban_jobs_meta_index on jobs.oban_jobs using gin (meta);
create index oban_jobs_state_cancelled_at_index on jobs.oban_jobs (state, cancelled_at);
create index oban_jobs_state_discarded_at_index on jobs.oban_jobs (state, discarded_at);
create index oban_jobs_state_queue_priority_scheduled_at_id_index
  on jobs.oban_jobs (state, queue, priority, scheduled_at, id);

-- One job per key, open or finished.
create unique index job_key on jobs.oban_jobs (queue, (args ->> 'key'));
