-- An empty `on_behalf_of` means nobody.
insert into audit.action (actor, on_behalf_of, name, target, outcome, facts)
values ($1, nullif($2::text, ''), $3, $4, $5, $6);
