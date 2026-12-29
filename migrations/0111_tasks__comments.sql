-- Owner: packages/tasks. The card survives the erasure of a team member.
-- Keep a digest, not another copy of the original text, for create retries.
alter table tasks.task add column created_text_digest text;

create table tasks.comment (
  task_id text not null references tasks.task (task_id) on delete cascade,
  comment_id text not null,
  position bigint generated always as identity,
  author text not null,
  kind text not null check (kind in ('person', 'agent', 'question', 'answer')),
  body text not null check (body <> ''),
  version int not null default 1 check (version > 0),
  created_at timestamptz not null default clock_timestamp(),
  question_id text,
  turn_id text,
  primary key (task_id, comment_id),
  check ((kind = 'person') = (turn_id is null)),
  check ((kind in ('question', 'answer')) = (question_id is not null))
);

create index comment_order on tasks.comment (task_id, position);
create index comment_author on tasks.comment (author) where kind in ('person', 'answer');
create index comment_turn on tasks.comment (turn_id) where turn_id is not null;

-- No content in retry receipts. Deleting a comment must not let a late retry
-- create it again or apply an old edit to newer content.
create table tasks.change_request (
  task_id text not null references tasks.task (task_id) on delete cascade,
  request_key text not null,
  digest text not null,
  primary key (task_id, request_key)
);

create unique index comment_agent_call on tasks.comment (turn_id, comment_id)
  where kind = 'agent';

-- Only the turn opened by the board (or claiming a personal task) may
-- publish to a card. A later cycle supersedes that turn, not the claim.
create table tasks.thread_run (
  task_id text not null,
  claim_no int not null,
  session_id text not null,
  turn_id text not null,
  starter text not null,
  primary key (task_id, turn_id),
  unique (task_id, claim_no),
  foreign key (task_id, claim_no) references tasks.claim (task_id, claim_no) on delete cascade
);
create index thread_turn on tasks.thread_run (turn_id);
create index thread_session on tasks.thread_run (session_id);

-- Keep the address, never the text. It outlives an edit or removal so a
-- person's erasure can still find all copies in another member's attempt.
create table tasks.thread_delivery (
  task_id text not null references tasks.task (task_id) on delete cascade,
  claim_no int not null,
  comment_id text not null,
  version int not null,
  author text not null,
  session_id text not null,
  turn_id text not null,
  sequence bigint not null,
  primary key (task_id, claim_no, comment_id, version),
  unique (session_id, sequence)
);
create index thread_author on tasks.thread_delivery (author);
