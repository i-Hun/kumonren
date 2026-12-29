select purpose, model from tasks.purpose_model where board_id = $1 order by purpose;
