-- Do not read the header, address or bytes of any key.
select exists (
  select 1 from mcp_hub.server_key where server = $1
) or exists (
  select 1 from mcp_hub.person_key where server = $1
) as present;
