//// Slice: stop the sandboxes that nobody has used for a while. The disks stay,
//// and the next start brings the files back.

import gleam/list
import gleam/result
import sandbox/domain.{type Name}
import sandbox/ports.{type Driver, type DriverError}

/// The side of those who use sandboxes. `claim` succeeds only for a sandbox that
/// nobody uses, and keeps commands out of it until `release`.
pub type Door {
  Door(claim: fn(Name) -> Claim, release: fn() -> Nil)
}

/// Whether the look may stop this sandbox now, or something is using it.
pub type Claim {
  Claimed
  InUse
}

/// One look at all sandboxes. Returns those it tried to stop. What failed is
/// tried again at the next look.
pub fn handle(
  driver: Driver,
  door: Door,
) -> Result(List(#(Name, Result(Nil, DriverError))), DriverError) {
  use names <- result.map(driver.awake())
  use name <- list.filter_map(names)
  case door.claim(name) {
    InUse -> Error(Nil)
    Claimed -> {
      let outcome = driver.stop(name)
      door.release()
      case outcome {
        // It was stopped or removed after the list was made.
        Error(ports.NotRunning) -> Ok(#(name, Ok(Nil)))
        Ok(Nil) | Error(ports.Unavailable(_)) | Error(ports.Refused(_)) ->
          Ok(#(name, outcome))
      }
    }
  }
}
