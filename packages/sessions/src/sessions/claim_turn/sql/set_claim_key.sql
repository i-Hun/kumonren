-- Gives the waiting turn to the claiming engine.
update sessions.turn
set claim_key = $2
where turn_id = $1;
