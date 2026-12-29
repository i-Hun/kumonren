-- Owner: packages/tasks. An attempt has a conversation even before the
-- deferred start claims the card. A later attempt has a different number.
create table tasks.stopped_attempt (
  task_id text not null references tasks.task (task_id),
  claim_no int not null,
  starter text not null,
  primary key (task_id, claim_no, starter)
);
