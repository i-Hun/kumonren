-- Owner: packages/delegation. Older hubs choose the opening turn at dispatch,
-- even when they insert a part after migration. Only new writers reserve it.
alter table delegation.split add column generation bigint not null default 0;
alter table delegation.part add column initial_id text not null default '';

-- An explicit continuation is a new turn, never a new part or a new deadline.
create table delegation.attempt (
  task_id text not null references delegation.part(task_id),
  ordinal bigint generated always as identity,
  previous_id text not null unique,
  turn_id text not null unique,
  primary key (task_id, ordinal),
  check (previous_id <> turn_id)
);

create table delegation.command (
  lead_turn_id text not null,
  command_key text not null,
  task_id text not null references delegation.part(task_id),
  attempt_id text not null,
  action text not null,
  digest text not null,
  response text not null,
  primary key (lead_turn_id, command_key)
);
create index command_part on delegation.command(task_id);
