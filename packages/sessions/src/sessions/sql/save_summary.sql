-- The caller holds the session and its live claim. Never cut at a queued,
-- unfinished, failed, stopped or foreign message.
insert into sessions.summary (writer_id, request_key, through_sequence, body, session_id)
select active.turn_id, $2, previous.message_sequence, $4, active.session_id
from sessions.turn active
join sessions.turn previous on previous.session_id = active.session_id
where active.turn_id = $1 and active.state = 'running' and active.stop_requested_at is null
  and previous.message_sequence = $3 and previous.state = 'done'
  and previous.message_sequence < active.message_sequence
returning through_sequence;
