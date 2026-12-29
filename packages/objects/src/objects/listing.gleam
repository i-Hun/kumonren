//// What a bucket holds, page after page.

import gleam/bool
import gleam/list
import gleam/order
import gleam/result
import gleam/string
import objects/domain
import objects/ports.{type Bucket, type Failure}

/// A page has at most so many names.
const page = 1000

/// All our names in a bucket, without those of an earlier one.
pub fn names(bucket: Bucket) -> Result(List(String), Failure) {
  next(bucket, "", [])
}

fn next(
  bucket: Bucket,
  after: String,
  found: List(String),
) -> Result(List(String), Failure) {
  use listed <- result.try(bucket.list(after))
  let ours = list.filter(listed, domain.is_name)
  case list.last(ours) {
    Ok(last) -> {
      use <- bool.guard(
        string.compare(last, after) != order.Gt,
        Error(ports.Defect("S3: a list that does not go on")),
      )
      next(bucket, last, list.append(ours, found))
    }
    Error(Nil) ->
      case list.length(listed) < page {
        True -> Ok(found)
        // More of ours may be behind them.
        False -> Error(ports.Defect("a bucket is full of other objects"))
      }
  }
}
