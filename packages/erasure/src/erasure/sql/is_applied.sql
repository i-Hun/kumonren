-- Whether this database holds that erasure or a later one of the same subject.
select subject
from erasure.tombstone
where kind = $1 and subject = $2 and erased_at >= $3;
