//// A bucket that takes the place of an earlier one. Whoever reads sees no
//// difference from the first moment, and `tidy` moves the objects over.

import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import objects/domain
import objects/ports.{type Bucket, type Failure, Bucket}

pub fn bucket(current: Bucket, earlier: Bucket) -> Bucket {
  Bucket(
    ..current,
    get: fn(name) {
      use found <- result.try(current.get(name))
      case found {
        Some(_) -> Ok(found)
        // The second look is for an object that was moved in between.
        None -> {
          use found <- result.try(earlier.get(name))
          use <- bool.guard(found != None, Ok(found))
          current.get(name)
        }
      }
    },
    delete: fn(name) {
      use _ <- result.try(current.delete(name))
      earlier.delete(name)
    },
    tidy: fn() { move(current, earlier, 0) },
  )
}

/// Page after page, until one brings nothing. It may break off anywhere: an
/// object leaves the earlier bucket only when the current one has it.
fn move(current: Bucket, earlier: Bucket, before: Int) -> Result(Int, Failure) {
  use names <- result.try(earlier.list())
  let #(moved, failed) =
    names
    |> list.filter(domain.is_name)
    |> list.map(move_one(current, earlier, _))
    |> result.partition
  // One bad object must not keep the ones after it.
  case int.sum(moved), failed {
    0, [] -> Ok(before)
    0, [failure, ..] -> Error(failure)
    count, _ -> move(current, earlier, before + count)
  }
}

fn move_one(
  current: Bucket,
  earlier: Bucket,
  name: String,
) -> Result(Int, Failure) {
  use found <- result.try(earlier.get(name))
  case found {
    None -> Ok(0)
    Some(content) -> {
      use <- bool.guard(
        !domain.is_content(name, content),
        Error(ports.Defect("other bytes in object " <> name)),
      )
      use _ <- result.try(current.put(name, content))
      earlier.delete(name) |> result.replace(1)
    }
  }
}
