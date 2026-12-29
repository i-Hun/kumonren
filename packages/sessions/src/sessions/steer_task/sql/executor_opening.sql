-- Only the automated board opening can be the initial executor, even after it ends.
select t.turn_id from sessions.turn t
join sessions.message m on m.session_id = t.session_id and m.sequence = t.message_sequence
where t.session_id = $1 and t.message_sequence = 1 and m.automated and m.request_key = $2;
