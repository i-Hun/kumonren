update erasure.tombstone
set disks = array_remove(disks, $1::text)
where $1::text = any(disks);
