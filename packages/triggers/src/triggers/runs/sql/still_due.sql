-- Serialize admission with a pause, revision or removal that stops the run.
select slot from triggers.run
where trigger_id = $1 and slot = $2 and state = 'due'
for update;
