-- A person may send the same words. Only a hub opening binds a card.
select t.turn_id from sessions.turn t
join sessions.message m on m.session_id = t.session_id and m.sequence = t.message_sequence
where t.session_id = $1 and t.message_sequence = $2 and m.automated
  and t.state = 'running' and t.stop_requested_at is null;
