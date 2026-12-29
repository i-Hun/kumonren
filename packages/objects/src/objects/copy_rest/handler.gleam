//// Slice: copy the objects of an earlier bucket that the current one lacks.
//// Nothing is deleted there. So it does no harm when both are the same bucket
//// under two addresses, or when another hub still copies the other way.

import gleam/bool
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/set.{type Set}
import objects/domain
import objects/listing
import objects/ports.{type Bucket, type Failure}

/// What became of one object of the earlier bucket.
type Outcome {
  Copied
  LeftAlone
}

/// Returns how many it copied. `is_stray` keeps out what `sweep` may delete
/// meanwhile: a late copy of it would stay for ever.
pub fn handle(
  bucket: Bucket,
  is_stray: fn(String) -> Result(Bool, Failure),
) -> Result(Int, Failure) {
  case bucket.earlier {
    None -> Ok(0)
    Some(earlier) -> {
      use here <- result.try(listing.names(bucket))
      use there <- result.try(listing.names(earlier))
      let here = set.from_list(here)
      let #(copied, failed) =
        there
        |> list.map(copy(bucket, earlier, here, is_stray, _))
        |> result.partition
      // One bad object must not keep the ones after it.
      case failed {
        [] -> Ok(list.count(copied, fn(outcome) { outcome == Copied }))
        [failure, ..] -> Error(failure)
      }
    }
  }
}

fn copy(
  current: Bucket,
  earlier: Bucket,
  here: Set(String),
  is_stray: fn(String) -> Result(Bool, Failure),
  name: String,
) -> Result(Outcome, Failure) {
  use <- bool.guard(set.contains(here, name), Ok(LeftAlone))
  use stray <- result.try(is_stray(name))
  use <- bool.guard(stray, Ok(LeftAlone))
  use found <- result.try(earlier.get(name))
  case found {
    None -> Ok(LeftAlone)
    Some(content) -> {
      use <- bool.guard(
        !domain.is_content(name, content),
        Error(ports.Defect("other bytes in object " <> name)),
      )
      current.put(name, content) |> result.replace(Copied)
    }
  }
}
