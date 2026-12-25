-- Fails without a database or without the tables of sessions.
select exists (select 1 from sessions.turn) as has_turns;
