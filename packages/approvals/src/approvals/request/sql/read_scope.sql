select board_id, principal
from approvals.card_scope
where request_id = $1;
