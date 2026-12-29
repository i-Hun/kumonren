insert into tasks.reorder_request (
  board_id, request_key, task_id, column_name, anchor, side
) values ($1, $2, $3, $4, $5, $6);
