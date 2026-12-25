//// A bucket that takes the place of an earlier one. Whoever reads sees no
//// difference from the first moment, while the copy is still under way.

import gleam/option.{None, Some}
import gleam/result
import objects/ports.{type Bucket, Bucket}

pub fn bucket(current: Bucket, earlier: Bucket) -> Bucket {
  Bucket(
    ..current,
    get: fn(name) {
      use found <- result.try(current.get(name))
      case found {
        Some(_) -> Ok(found)
        None -> earlier.get(name)
      }
    },
    delete: fn(name) {
      use _ <- result.try(earlier.delete(name))
      current.delete(name)
    },
    check: fn() {
      use _ <- result.try(current.check())
      earlier.check()
      |> result.map_error(fn(failure) {
        case failure {
          ports.Defect(detail:) -> ports.Defect("the earlier one: " <> detail)
          ports.Unavailable -> failure
        }
      })
    },
    earlier: Some(earlier),
  )
}
