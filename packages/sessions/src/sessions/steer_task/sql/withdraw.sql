-- An offered prefix must still match the journal when its engine acknowledges it.
update sessions.message set delivery = 'cancelled', target_turn_id = null
where session_id = $1 and sequence = $2 and delivery = 'current'
  and not offered and journal_key is null and request_key like 'task-comment/%';
