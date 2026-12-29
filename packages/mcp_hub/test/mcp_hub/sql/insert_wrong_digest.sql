-- A digest that does not belong to the body. The check must refuse this.
insert into mcp_hub.document (name, sha256, body)
values ($1, '0000000000000000000000000000000000000000000000000000000000000000', $2);
