-- Deletes the reads of a turn. The trigger must refuse this.
delete from mcp_hub.document_read
where turn_id = $1;
