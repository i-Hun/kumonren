-- Everything in one scope. Names the digests of the texts that were there.
with labels as (
  delete from registry.resource_label where scope = $1
),
resources as (
  delete from registry.resource where scope = $1
)
delete from registry.resource_version
where scope = $1
returning sha256;
