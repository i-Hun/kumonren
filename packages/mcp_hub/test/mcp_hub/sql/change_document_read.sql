-- Changes a row of reads. The trigger must refuse this.
update mcp_hub.document_read
set document_name = document_name
where turn_id = $1;
