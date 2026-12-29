-- One row for each subject. A later erasure moves its time on and adds disks.
-- A time of 0 is now.
insert into erasure.tombstone as t (kind, subject, erased_at, disks)
values (
  $1,
  $2,
  coalesce(
    nullif($3::bigint, 0),
    (extract(epoch from clock_timestamp()) * 1000000)::bigint
  ),
  $4::text[]
)
on conflict (kind, subject) do update
set erased_at = greatest(t.erased_at, excluded.erased_at),
  disks = array(select distinct unnest(t.disks || excluded.disks));
