//// Which objects a bucket lacks, with buckets in the memory.

import objects/domain
import objects/find_missing/handler
import objects/memory
import objects/ports.{Bucket}
import objects/replacing

/// The word that the earlier bucket may go comes from here.
pub fn what_only_the_earlier_bucket_has_is_missing_test() -> Nil {
  let earlier = memory.bucket()
  let current = memory.bucket()
  let old = domain.name(<<1>>, <<0:128>>)
  let new = domain.name(<<2>>, <<0:128>>)
  assert earlier.put(old, <<1>>) == Ok(Nil)
  assert current.put(new, <<2>>) == Ok(Nil)
  let bucket = replacing.bucket(current, earlier)
  assert handler.handle(bucket, [old, new]) == Ok([old])
  assert current.put(old, <<1>>) == Ok(Nil)
  assert handler.handle(bucket, [old, new]) == Ok([])
}

pub fn no_answer_is_no_success_test() -> Nil {
  let away = Bucket(..memory.bucket(), list: fn(_) { Error(ports.Unavailable) })
  assert handler.handle(away, []) == Error(ports.Unavailable)
}
