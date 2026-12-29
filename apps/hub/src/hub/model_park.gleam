//// A turn that sleeps until a model may be asked again.

import gleam/int
import gleam/result
import model_routes
import pog

/// How often a turn may wait for a reset before it fails.
const resumes_maximum = 8

const wait_minimum_ms = 1000

/// A day, as long as a route cools at most.
const wait_maximum_ms = 86_400_000

/// Why the turn does not sleep.
pub type Awake {
  /// It has waited too often.
  Exhausted
  /// The wait could not be stored: the same request may be sent again.
  NotSaved
}

/// `Ok` when the turn now sleeps for `wait_ms`.
pub fn park(
  database: pog.Connection,
  turn_id: String,
  wait_ms: Int,
) -> Result(Nil, Awake) {
  let wait_ms = int.clamp(wait_ms, wait_minimum_ms, wait_maximum_ms)
  use resumes <- result.try(
    model_routes.park(database, turn_id, wait_ms)
    |> result.replace_error(NotSaved),
  )
  case resumes > resumes_maximum {
    True -> Error(Exhausted)
    False -> Ok(Nil)
  }
}
