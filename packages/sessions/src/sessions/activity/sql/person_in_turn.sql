-- Whether a person wrote the opening or any correction of this turn.
select exists (
  select 1 from sessions.turn t
  join sessions.message m on m.session_id = t.session_id
    and (m.sequence = t.message_sequence or m.target_turn_id = t.turn_id)
  where t.turn_id = $1 and not m.automated
) as present;
