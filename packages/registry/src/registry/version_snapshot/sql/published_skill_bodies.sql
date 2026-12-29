-- Digest identity deduplicates the same body across versions and scopes.
select distinct on (sha256) body
from registry.resource_version
where kind = 'skill' and state = 'published' and sha256 = any($1);
