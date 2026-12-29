-- Owner: packages/sessions. A claim key identifies exactly one lease, even
-- after the turn has been handed to a different engine.
create table sessions.claim_request (
  claim_key text primary key,
  turn_id text not null references sessions.turn (turn_id)
);

insert into sessions.claim_request (claim_key, turn_id)
select claim_key, turn_id from sessions.turn where claim_key is not null;

-- A turn is bound on its first claim, not at submission. NULL is unbound
-- (including pre-upgrade claims); the empty string denotes no sandbox.
alter table sessions.turn add column sandbox_name text;

-- Expiration, release and a pending Stop leave the turn running. Only that
-- same turn may be reclaimed in this sandbox until it actually ends.
create unique index one_running_turn_per_sandbox on sessions.turn (sandbox_name)
where state = 'running' and sandbox_name <> '';
