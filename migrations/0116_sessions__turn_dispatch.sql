-- A single engine journal mark can cover several simultaneous gateway calls.
-- Only the first dispatch of a member starts its clock. A completed member
-- keeps its key but no longer protects the turn.
create table sessions.turn_dispatch (
  turn_id text not null references sessions.turn on delete cascade,
  call_id text not null,
  claim_number bigint not null,
  deadline timestamptz,
  primary key (turn_id, claim_number, call_id)
);

create index turn_dispatch_pending on sessions.turn_dispatch (turn_id, claim_number, deadline)
  where deadline is not null;

-- A local command may still be running when an external call returns.
alter table sessions.turn
  add column local_until timestamptz,
  add column local_unknown boolean not null default false;
