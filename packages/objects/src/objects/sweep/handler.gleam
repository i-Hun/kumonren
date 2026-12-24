//// Slice: delete the objects that no record names. A pass that breaks off is
//// finished by the next one.

import gleam/list
import gleam/option.{None, Some}
import gleam/result
import objects/ports.{type Bucket, type Failure, type Strays}

/// Returns how many are gone. The first failure is told, but it keeps nothing
/// from the objects after it.
pub fn handle(strays: Strays, bucket: Bucket) -> Result(Int, Failure) {
  use names <- result.try(strays.doom())
  let #(gone, failed) = {
    use #(gone, failed), name <- list.fold(names, #(0, None))
    let outcome = {
      use _ <- result.try(bucket.delete(name))
      strays.forget(name)
    }
    case outcome {
      Ok(Nil) -> #(gone + 1, failed)
      Error(failure) -> #(gone, option.or(failed, Some(failure)))
    }
  }
  case failed {
    None -> Ok(gone)
    Some(failure) -> Error(failure)
  }
}
