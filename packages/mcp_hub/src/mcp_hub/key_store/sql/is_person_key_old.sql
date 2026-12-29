-- No row when this key is not kept any more. Two minutes are longer than a call
-- takes from here to its server.
select
  coalesce(expires_at < clock_timestamp() + interval '2 minutes', false) as old
from mcp_hub.person_key
where server = $1
  and person = $2
  and sealed = $3;
