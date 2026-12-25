-- Owner: packages/tasks. Applied migrations are never edited; add a new file.

-- How a card of the agent runs. A card without a row is classic and starts by
-- hand. `start_at` and `start_by` are a deferred start, in unix seconds, and the
-- member as whom the hub starts it; `start_claim` is the attempts it had then, so
-- that a schedule starts at most once. `start_tried` is when a start last did not
-- finish, so that such a card waits behind the others; `start_note` says why.
create table tasks.plan (
  task_id text primary key references tasks.task (task_id),
  mode text not null check (mode in ('classic', 'goal')),
  criterion text check (char_length(criterion) between 1 and 4000),
  check_command text check (char_length(check_command) between 1 and 4000),
  max_cycles int not null default 20 check (max_cycles between 1 and 100),
  budget_micro bigint check (budget_micro > 0),
  deadline bigint check (deadline > 0),
  start_at bigint check (start_at > 0),
  start_by text,
  start_claim int,
  start_tried bigint,
  start_note text,
  constraint plan_criterion_only_for_goal
    check ((mode = 'goal') = (criterion is not null)),
  constraint plan_start_names_its_member
    check ((start_at is null) = (start_by is null))
);

create index plan_due on tasks.plan (start_at) where start_at is not null;

-- One cycle of one attempt of a goal card. The row is written before its message
-- is sent, so `message_sequence` follows. A row without `verdict` is open.
create table tasks.cycle (
  task_id text not null,
  claim_no int not null,
  cycle_no int not null check (cycle_no >= 1),
  session_id text not null,
  message_sequence int,
  turn_id text,
  verdict text check (verdict in (
    'passed', 'failed', 'unreadable', 'judge_failed', 'check_missing'
  )),
  gaps text check (char_length(gaps) <= 8000),
  evidence_digest text,
  exit_code int,
  output text check (char_length(output) <= 8000),
  judge_cost_micro bigint not null default 0 check (judge_cost_micro >= 0),
  primary key (task_id, claim_no, cycle_no),
  foreign key (task_id, claim_no) references tasks.claim (task_id, claim_no)
);

create index cycle_session on tasks.cycle (session_id);

-- What the engine says the check command of a turn gave.
create table tasks.command_result (
  turn_id text primary key,
  exit_code int not null,
  output text not null check (char_length(output) <= 8000)
);
