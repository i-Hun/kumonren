-- How many of these ids name nobody whom the directory has now.
select count(*) as unknown
from unnest($1::text[]) as member
where not exists (
  select from directory.entry where id = member and not removed
);
