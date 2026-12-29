//// Slice: which of these objects the bucket does not hold. An earlier bucket does
//// not count.

import gleam/list
import gleam/result
import gleam/set
import objects/listing
import objects/ports.{type Bucket, type Failure}

pub fn handle(
  bucket: Bucket,
  names: List(String),
) -> Result(List(String), Failure) {
  use here <- result.map(listing.names(bucket))
  let here = set.from_list(here)
  list.filter(names, fn(name) { !set.contains(here, name) })
}
