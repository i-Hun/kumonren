-- The kept results, addresses and planned values of the calls of these turns.
with steps as (
  delete from mcp_calls.step where turn_id = any($1::text[])
)
delete from mcp_calls.call where turn_id = any($1::text[]);
