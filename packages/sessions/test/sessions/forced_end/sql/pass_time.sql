-- As if so many seconds had passed since the turn ended and its mailboxes were
-- last taken.
with ended as (
  update sessions.turn
  set finished_at = finished_at - make_interval(secs => $2)
  where turn_id = $1
)
update sessions.script_mailbox
set next_attempt_at = next_attempt_at - make_interval(secs => $2)
where turn_id = $1;
