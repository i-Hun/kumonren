-- Stores one event and moves the history to it.
with stored as (
  insert into history.event (turn_id, sequence, request_key, kind, body)
  values ($1, $2, $3, $4, $5)
  returning sequence
)
update history.turn
set last_sequence = (select sequence from stored)
where turn_id = $1;
