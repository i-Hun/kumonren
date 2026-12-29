-- Written in the transaction that uses the yes, before anything is sent.
insert into approvals.send (turn_id, call_id, request_id)
values ($1, $2, $3);
