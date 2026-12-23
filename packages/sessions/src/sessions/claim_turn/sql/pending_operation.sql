-- Recheck *after* winning the running-sandbox index. A rival unseen in the
-- candidate snapshot could have acquired, used and ended its turn by now.
select operation_id from sessions.sandbox_operation
where sandbox_name = $1 and turn_id <> $2 and finished_at is null
limit 1;
