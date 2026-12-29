select digest from tasks.board_request
where board_id = $1 and operation = $2 and request_key = $3;
