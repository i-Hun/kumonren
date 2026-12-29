-- Owner: packages/tasks. Applied migrations are never edited; add a new file.

-- A stuck card that the hub handed to the agent of its creating conversation
--: which block or question, and a digest of its reason. No text.
create table tasks.handed (
  task_id text not null references tasks.origin (task_id) on delete cascade,
  claim_no int not null,
  comment_id text not null default '',
  reason_digest text not null,
  primary key (task_id, claim_no, comment_id)
);

-- What that agent decided about the card, as codes, one row per tool call.
create table tasks.tried (
  task_id text not null references tasks.origin (task_id) on delete cascade,
  position bigint generated always as identity,
  decision text not null,
  request_key text not null,
  primary key (task_id, position),
  unique (task_id, request_key)
);
