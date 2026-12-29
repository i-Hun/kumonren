-- Owner: packages/sessions. Applied migrations are never edited; add a new file.

-- No identifiers or text. PostgreSQL delivers at commit, folding identical
-- hints in one transaction (e.g. accepting a message and opening its turn).
create function sessions.notify_work() returns trigger language plpgsql as $$
begin
  notify kumonren_work;
  return null;
end
$$;

create trigger message_queued
after insert on sessions.message
for each row when (new.delivery = 'next')
execute function sessions.notify_work();

-- Also covers the next opening when the previous turn ends.
create trigger turn_opened
after insert on sessions.turn
for each row when (new.state = 'running')
execute function sessions.notify_work();

-- A release shortens the lease. An answer clears the wait without a new
-- claim. A turn that ends or waits may free a sandbox or a slot beside it.
-- Neither a claim nor a routine renewal should wake idle engines.
create trigger turn_available
after update of lease_expires_at, waiting_until, state on sessions.turn
for each row when (
  old.state = 'running' and (
    (new.state = 'running' and new.stop_requested_at is null
      and new.waiting_until is null and (
        new.lease_expires_at < old.lease_expires_at
        or (old.waiting_until is not null and new.claim_number = old.claim_number)
      ))
    or (old.sandbox_name <> '' and (
      new.state <> 'running'
      or (old.waiting_until is null and new.waiting_until is not null)
    ))
  )
)
execute function sessions.notify_work();

-- An admitted operation can block another turn even after its own turn ends.
create trigger operation_finished
after update of finished_at on sessions.sandbox_operation
for each row when (old.finished_at is null and new.finished_at is not null)
execute function sessions.notify_work();

create function sessions.notify_stop() returns trigger language plpgsql as $$
begin
  notify kumonren_stop;
  return null;
end
$$;

create trigger stop_requested
after update of stop_requested_at on sessions.turn
for each row when (old.stop_requested_at is null and new.stop_requested_at is not null)
execute function sessions.notify_stop();
