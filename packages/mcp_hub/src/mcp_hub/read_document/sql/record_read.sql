-- Marks that this turn has read this document. A repeat keeps one row and
-- returns none, so it is not recorded twice.
insert into mcp_hub.document_read (turn_id, document_name)
values ($1, $2)
on conflict (turn_id, document_name) do nothing
returning document_name;
