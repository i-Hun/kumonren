-- A person connects a server that they may have disconnected.
delete from mcp_hub.person_left
where server = $1
  and person = $2;
