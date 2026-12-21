-- Owner: packages/jobs. Applied migrations are never edited; add a new file.
create schema jobs;

-- `run_at` is the moment from which a worker may take the job. A claim moves it
-- to the end of the lease, so a job of a dead worker becomes free by itself.
-- `attempt` grows with every claim and proves who holds the job now.
create table jobs.job (
  queue text not null,
  job_key text not null,
  payload text not null,
  state text not null default 'open' check (state in ('open', 'done', 'failed')),
  run_at timestamptz not null default now(),
  attempt integer not null default 0,
  attempt_limit integer not null check (attempt_limit > 0),
  last_error text,
  created_at timestamptz not null default now(),
  finished_at timestamptz,
  primary key (queue, job_key)
);

create index job_open on jobs.job (queue, run_at) where state = 'open';
