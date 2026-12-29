-- A test changes a text without the rules of the module. The digest fits.
update registry.resource_version
set body = $2::text, sha256 = encode(sha256(convert_to($2::text, 'UTF8')), 'hex')
where scope = $1;
