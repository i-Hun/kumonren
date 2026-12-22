-- The documents this turn has read, with their bodies.
select document.name, document.sha256, document.body
from mcp_hub.document_read
join mcp_hub.document on document.name = document_read.document_name
where document_read.turn_id = $1
order by document.name;
