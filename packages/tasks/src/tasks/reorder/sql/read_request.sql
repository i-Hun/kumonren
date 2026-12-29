select task_id, column_name, anchor, side
from tasks.reorder_request
where board_id = $1 and request_key = $2;
