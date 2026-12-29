-- Owner: packages/tasks. Applied migrations are never edited; add a new file.
create schema tasks;

-- One task of one board. `created_parents` is what the task was created with:
-- links change later, and a repeated create is compared with this.
--
-- A lease that ran out leaves the task running until the next claim:
-- `lease_until` is compared with the clock of the database.
create table tasks.task (
  task_id text primary key,
  board_id text not null,
  title text not null,
  body text not null,
  review_required boolean not null,
  created_parents text[] not null,
  status text not null
    check (status in (
      'todo', 'ready', 'running', 'blocked', 'review', 'done', 'cancelled'
    )),
  claim_no int not null default 0,
  lease_until timestamptz,
  block_reason text
    check (block_reason in ('needs_input', 'no_access', 'transient')),
  block_note text check (block_note <> ''),
  created_at timestamptz not null default clock_timestamp(),
  -- The target of the keys of `link`, so that both ends are on one board.
  unique (task_id, board_id),
  constraint task_lease_only_while_running
    check ((status = 'running') = (lease_until is not null)),
  constraint task_block_reason_only_while_blocked
    check ((status = 'blocked') = (block_reason is not null)),
  constraint task_block_note_with_reason
    check ((block_reason is null) = (block_note is null))
);

-- The child waits until the parent is done.
create table tasks.link (
  parent_id text not null,
  child_id text not null,
  board_id text not null,
  primary key (parent_id, child_id),
  constraint link_not_to_itself check (parent_id <> child_id),
  foreign key (parent_id, board_id) references tasks.task (task_id, board_id),
  foreign key (child_id, board_id) references tasks.task (task_id, board_id)
);

create index link_child on tasks.link (child_id);

-- One attempt. `outcome` says how it ended, `owner_answer` what the owner did
-- with that end. Both tell a repeated call from a stale one.
create table tasks.claim (
  task_id text not null references tasks.task (task_id),
  claim_no int not null,
  claim_key text not null unique,
  worker_id text not null,
  outcome text
    check (outcome in (
      'finished', 'blocked', 'released', 'expired', 'cancelled'
    )),
  block_reason text
    check (block_reason in ('needs_input', 'no_access', 'transient')),
  block_note text,
  owner_answer text
    check (owner_answer in ('unblocked', 'accepted', 'sent_back')),
  primary key (task_id, claim_no),
  constraint claim_block_only_when_blocked
    check (
      (outcome is not distinct from 'blocked') = (block_reason is not null)
      and (block_reason is null) = (block_note is null)
    )
);
