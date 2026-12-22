-- Deletes a document. The trigger must refuse this.
delete from mcp_hub.document
where name = $1;
