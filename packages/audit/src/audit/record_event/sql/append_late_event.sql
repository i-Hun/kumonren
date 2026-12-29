-- Stores money of an admitted request that became known after the final event.
-- The journal of the turn stays closed; the event gets a number of its own
-- series under the counter row the caller already locked.
insert into audit.late_event (turn_id, sequence, kind, facts)
values (
  $1,
  (select coalesce(max(sequence), 0) + 1 from audit.late_event where turn_id = $1),
  $2,
  $3
);
