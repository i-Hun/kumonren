//// A turn that sleeps until a model may be asked again.

import gleam/bool
import gleam/int
import gleam/list
import gleam/result
import model_routes
import pog

/// How often a turn may wait for a reset before it fails.
const resumes_maximum = 8

const wait_minimum_ms = 1000

/// What a turn sleeps through an outage after each time that it woke and found
/// the provider still away: some hours in all.
const outage_pauses_ms = [30_000, 120_000, 600_000, 1_800_000, 3_600_000]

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

/// Parks a turn whose provider cannot answer and did not say until when, for at
/// least `at_least_ms`. Gives how long it sleeps.
pub fn outage(
  database: pog.Connection,
  turn_id: String,
  at_least_ms: Int,
) -> Result(Int, Awake) {
  let first = int.max(pause_ms(1), at_least_ms)
  use resumes <- result.try(
    model_routes.park(database, turn_id, first)
    |> result.replace_error(NotSaved),
  )
  use <- bool.guard(resumes > resumes_maximum, Error(Exhausted))
  case int.max(pause_ms(resumes), at_least_ms) {
    wait_ms if wait_ms == first -> Ok(first)
    // The same sleep, now with its length: this is no further resume.
    wait_ms ->
      model_routes.park(database, turn_id, wait_ms)
      |> result.replace(wait_ms)
      |> result.replace_error(NotSaved)
  }
}

/// The pause after so many resumes; the last one holds for all later ones.
fn pause_ms(resumes: Int) -> Int {
  list.drop(
    outage_pauses_ms,
    int.clamp(resumes - 1, 0, list.length(outage_pauses_ms) - 1),
  )
  |> list.first
  |> result.unwrap(wait_minimum_ms)
}
