-- Owner: packages/sessions. Deleting a turn looks for the rows that point to
-- it. Without an index each deleted turn reads both tables whole.
create index sandbox_operation_by_turn on sessions.sandbox_operation (turn_id);
create index claim_request_by_turn on sessions.claim_request (turn_id);
