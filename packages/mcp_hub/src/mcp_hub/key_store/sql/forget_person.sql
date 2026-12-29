-- All keys of a person.
delete from mcp_hub.person_key
where person = $1;
