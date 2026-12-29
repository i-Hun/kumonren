-- Include child calls: an aggregate report is not a receipt for its rows.
select 1 as pending from mcp_calls.call
where turn_id = $1 and result is null
limit 1;
