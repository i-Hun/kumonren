-- Renewal changes only the lease. A warning belongs to the work, not the worker.
alter table sessions.turn
  add column progress_at timestamptz not null default now(),
  add column progress_step text not null default 'starting',
  add column protected_until timestamptz,
  add column warned_at timestamptz,
  add column stall_recoveries integer not null default 0 check (stall_recoveries >= 0),
  add column pause_reason text check (pause_reason in ('outcome_unknown', 'recovery_limit'));
