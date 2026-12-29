-- All of them, for the file that a restore reads.
select kind, subject, erased_at
from erasure.tombstone
order by erased_at, kind, subject;
