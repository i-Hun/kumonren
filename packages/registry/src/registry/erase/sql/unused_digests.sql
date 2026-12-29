-- Which of these texts no version has any more.
select given.digest::text as digest
from unnest($1::text[]) as given (digest)
where not exists (
  select 1 from registry.resource_version v where v.sha256 = given.digest
);
