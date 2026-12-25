-- What the check command of a turn gave.
select exit_code, output
from tasks.command_result
where turn_id = $1;
