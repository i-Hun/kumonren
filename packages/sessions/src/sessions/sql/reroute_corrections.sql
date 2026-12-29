-- Called under the session and turn locks on Stop or failure.
-- A task comment belongs only to this attempt. Unlike a conversation message
-- it must never open a fresh turn on behalf of the starter.
update sessions.message
set delivery = case when request_key like 'task-comment/%' then 'cancelled' else 'next' end,
    target_turn_id = null, offered = false
where target_turn_id = $1 and journal_key is null and not turn_only;
