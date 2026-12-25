-- `wanted` holds a JSON list of places for each line.
insert into mcp_calls.step (turn_id, list_id, number, digest, wanted, tool)
select
  $1, $2, line.number, line.digest,
  array(select jsonb_array_elements_text(line.wanted::jsonb)),
  line.tool
from unnest($3::integer[], $4::text[], $5::text[], $6::text[])
  as line (number, digest, wanted, tool);
