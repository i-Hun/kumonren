select purpose, model from tasks.purpose_backup
where board_id = $1
order by purpose, position;
