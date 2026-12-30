-- The same row used for version and label writes. Do not wait behind a writer.
select name from registry.resource
where scope = $1 and kind = $2 and name = $3
for share nowait;
