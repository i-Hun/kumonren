-- Never charge a person's later turn to the program of an executor's lead.
select t.turn_id from sessions.turn t
join sessions.message m on m.session_id = t.session_id and m.sequence = t.message_sequence
where t.session_id = $1 and t.state = 'running' and m.automated
  and (t.turn_id = $2 or ($2 = '' and t.message_sequence = 1));
