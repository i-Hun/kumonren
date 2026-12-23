-- The session and turn stay locked until the answer commits.
select sequence from sessions.message
where target_turn_id = $1 and journal_key is null
limit 1;
