-- Starts a waiting turn for one message.
insert into sessions.turn (turn_id, session_id, message_sequence)
values ($1, $2, $3);
