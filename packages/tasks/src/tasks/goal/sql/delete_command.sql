-- The turn brought no result of its check command.
delete from tasks.command_result
where turn_id = $1;
