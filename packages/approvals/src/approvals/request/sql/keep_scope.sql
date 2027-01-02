insert into approvals.card_scope (request_id, board_id, principal)
values ($1, $2, $3)
on conflict (request_id) do nothing;
