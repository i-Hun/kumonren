-- A replay resumes at the next model request, not at a summary or tool event.
select count(*) as replies from history.event
where turn_id = $1 and kind = 'model_reply';
