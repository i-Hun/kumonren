-- A tool result can be the engine's report of a lost HTTP reply. Only the
-- receipt tells us whether the receiver's answer was actually saved.
select 1 as pending from approvals.send
where turn_id = $1 and result is null
limit 1;
