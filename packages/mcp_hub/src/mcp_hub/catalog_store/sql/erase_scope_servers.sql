with selected as (
  select name from mcp_hub.server where scope = $1
),
shared_keys as (
  delete from mcp_hub.server_key using selected where server_key.server = selected.name
),
personal_keys as (
  delete from mcp_hub.person_key using selected where person_key.server = selected.name
),
people_left as (
  delete from mcp_hub.person_left using selected where person_left.server = selected.name
)
delete from mcp_hub.server using selected where server.name = selected.name;
