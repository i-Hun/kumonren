select model, source from tasks.model_pin
where board_id = $1 and purpose = $2 and operation = $3;
