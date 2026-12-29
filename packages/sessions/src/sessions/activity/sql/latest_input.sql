-- Select the newest sequence even if its receipt is untrusted, queued,
-- cancelled or erased. An older authorization must not be revived.
select m.personal_author,
  coalesce(convert_from(substring(convert_to(m.body, 'UTF8'),
    1, m.personal_input_bytes), 'UTF8'), '') as body,
  -- A receipt without a correction target belongs only to its unique opening
  -- (`turn_once_per_message`). A correction's original target is immutable.
  coalesce((case when m.personal_target_turn is null then m.sequence = t.message_sequence
    else m.personal_target_turn = t.turn_id and m.target_turn_id = t.turn_id end)
    and m.delivery <> 'cancelled' and t.undone_by is null, false) as in_turn
from sessions.turn t
join sessions.session s on s.session_id = t.session_id
join sessions.message m on m.session_id = s.session_id and m.sequence = s.last_sequence
where t.turn_id = $1;
