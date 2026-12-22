-- Moves the history to its newest event.
update history.turn
set last_sequence = $2
where turn_id = $1;
