//// What a bucket holds, page after page.

import gleam/bool
import gleam/list
import gleam/option.{None, Some}
import gleam/order
import gleam/result
import gleam/string
import objects/domain
import objects/ports.{type Bucket, type Failure}

/// A page has at most so many names.
const page = 1000

const stalled = Error(ports.Defect("S3: a list that does not go on"))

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
  case listed {
    ports.ScopedPage(names, None) -> Ok(list.append(names, found))
    ports.ScopedPage(names, Some(cursor)) -> {
      use <- bool.guard(cursor == after, stalled)
      next(bucket, cursor, list.append(names, found))
    }
    ports.RootPage(keys) -> {
      let ours = list.filter(keys, domain.is_name)
      case list.last(ours) {
        Ok(last) -> {
          use <- bool.guard(string.compare(last, after) != order.Gt, stalled)
          next(bucket, last, list.append(ours, found))
        }
        Error(Nil) ->
          case list.length(keys) < page {
            True -> Ok(found)
            // More of ours may be behind them.
            False -> Error(ports.Defect("a bucket is full of other objects"))
          }
      }
    }
  }
}
