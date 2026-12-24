//// Slice: delete the objects that no record names. A pass that breaks off is
//// finished by the next one.

import gleam/list
import gleam/option.{None, Some}
import gleam/result
import objects/ports.{type Bucket, type Failure, type Strays}

/// Takes some after some until nothing more goes, and returns how many are gone.
/// The first failure is told, but it keeps nothing from the other objects.
pub fn handle(strays: Strays, bucket: Bucket) -> Result(Int, Failure) {
  go_on(strays, bucket, 0)
}

fn go_on(strays: Strays, bucket: Bucket, before: Int) -> Result(Int, Failure) {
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
  case gone, failed {
    0, None -> Ok(before)
    0, Some(failure) -> Error(failure)
    // Those that failed come back with the next ones.
    _, _ -> go_on(strays, bucket, before + gone)
  }
}
