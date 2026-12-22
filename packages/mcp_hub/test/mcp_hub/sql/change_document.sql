-- Changes a document. The trigger must refuse this.
update mcp_hub.document
set body = 'changed'
where name = $1;
