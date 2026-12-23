-- A test changes the state without the rules of the module.
update registry.resource_version set state = $3 where scope = $1 and version = $2;
