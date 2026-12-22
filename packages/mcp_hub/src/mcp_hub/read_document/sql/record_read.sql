-- Marks that this turn has read this document. Repeats keep one row.
insert into mcp_hub.document_read (turn_id, document_name)
values ($1, $2)
on conflict (turn_id, document_name) do nothing;
