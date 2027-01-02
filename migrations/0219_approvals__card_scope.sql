-- Owner: packages/approvals. Applied migrations are never edited; add a new file.
-- This scope records why the extra recipients were included, even if the team is deleted.
create table approvals.card_scope (
  request_id text primary key references approvals.request (request_id) on delete cascade,
  board_id text not null,
  principal text not null
);
