select erased_at from erasure.tombstone where kind = $1 and subject = $2;
