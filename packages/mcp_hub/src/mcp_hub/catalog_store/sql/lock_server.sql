-- Publication, staging, and reviewed activation serialize on this row.
select scope, distribution_managed
from mcp_hub.server
where name = $1
for update;
