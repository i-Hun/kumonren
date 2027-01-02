-- The turn as it stands a day after it was opened.
update sessions.turn set claim_order = claim_order - interval '1 day'
where turn_id = $1;
