-- Owner: packages/sessions. Applied migrations are never edited; add a new file.

-- A claim is a lease: claim_number counts the claims of one turn, and
-- lease_expires_at ends the current one. Only the clock of the database counts.
alter table sessions.turn
  add column claim_number bigint not null default 0 check (claim_number >= 0),
  add column lease_expires_at timestamptz;

-- An old claim has no number in its token, so it is expired at once.
update sessions.turn
set claim_number = 1, lease_expires_at = clock_timestamp()
where claim_key is not null;

alter table sessions.turn
  add constraint claimed_turn_has_number check ((claim_key is null) = (claim_number = 0)),
  add constraint claimed_turn_has_lease check ((claim_key is null) = (lease_expires_at is null));

-- Whether a running turn may be claimed depends on the time, so the index holds
-- all of them.
drop index sessions.turn_waiting;

create index turn_running on sessions.turn (created_at, turn_id)
where state = 'running';
