-- The disks that are still to be removed.
select distinct disk::text as disk
from erasure.tombstone, unnest(disks) as disk;
