//// Slice: copy the objects of an earlier bucket that the current one lacks.
//// Nothing is deleted there. So it does no harm when both are the same bucket
//// under two addresses, or when another hub still copies the other way.

import gleam/bool
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/set.{type Set}
import objects/domain
import objects/ports.{type Bucket, type Failure}

/// A page of a list has at most so many names.
const page = 1000

/// Returns how many it copied. After `Ok` the earlier bucket is not needed any
/// more, unless a hub still writes there. `is_stray` keeps out what `sweep` may
/// delete meanwhile: a late copy of it would stay for ever.
pub fn handle(
  bucket: Bucket,
  is_stray: fn(String) -> Result(Bool, Failure),
) -> Result(Int, Failure) {
  case bucket.earlier {
    None -> Ok(0)
    Some(earlier) -> {
      use here <- result.try(names(bucket, "", []))
      use there <- result.try(names(earlier, "", []))
      let here = set.from_list(here)
      let #(copied, failed) =
        there
        |> list.map(copy(bucket, earlier, here, is_stray, _))
        |> result.partition
      // One bad object must not keep the ones after it.
      case failed {
        [] -> Ok(list.count(copied, fn(is_new) { is_new }))
        [failure, ..] -> Error(failure)
      }
    }
  }
}

/// All our names in a bucket.
fn names(
  bucket: Bucket,
  after: String,
  found: List(String),
) -> Result(List(String), Failure) {
  use listed <- result.try(bucket.list(after))
  let ours = list.filter(listed, domain.is_name)
  case list.last(ours) {
    Ok(last) -> names(bucket, last, list.append(ours, found))
    Error(Nil) ->
      case list.length(listed) < page {
        True -> Ok(found)
        // More of ours may be behind them.
        False -> Error(ports.Defect("a bucket is full of other objects"))
      }
  }
}

fn copy(
  current: Bucket,
  earlier: Bucket,
  here: Set(String),
  is_stray: fn(String) -> Result(Bool, Failure),
  name: String,
) -> Result(Bool, Failure) {
  use <- bool.guard(set.contains(here, name), Ok(False))
  use stray <- result.try(is_stray(name))
  use <- bool.guard(stray, Ok(False))
  use found <- result.try(earlier.get(name))
  case found {
    None -> Ok(False)
    Some(content) -> {
      use <- bool.guard(
        !domain.is_content(name, content),
        Error(ports.Defect("other bytes in object " <> name)),
      )
      current.put(name, content) |> result.replace(True)
    }
  }
}
