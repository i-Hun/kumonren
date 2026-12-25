-- The same key under another secret, if the last one is still there.
update mcp_hub.server_key
set sealed = $3
where server = $1
  and sealed = $2
returning true as done;
