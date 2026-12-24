//// Images of turns that are over. No other turn can name them, so nobody can see
//// them any more (ADR-0072).

import gleam/list
import gleam/result
import gleam/string
import images
import pog
import sessions

/// Returns how many images are gone.
pub fn remove(db: pog.Connection) -> Result(Int, String) {
  use turns <- result.try(images.turns(db) |> result.map_error(string.inspect))
  use removed, turn_id <- list.try_fold(turns, 0)
  use over <- result.try(is_over(db, turn_id))
  case over {
    True ->
      images.forget(db, turn_id:)
      |> result.map(fn(count) { removed + count })
      |> result.map_error(string.inspect)
    False -> Ok(removed)
  }
}

/// A turn never starts again after its end.
fn is_over(db: pog.Connection, turn_id: String) -> Result(Bool, String) {
  use state <- result.map(
    sessions.read_turn(db, turn_id:) |> result.map_error(string.inspect),
  )
  case state {
    sessions.Running | sessions.Waiting | sessions.Stopping -> False
    sessions.Stopped | sessions.Done(..) | sessions.Failed(..) -> True
  }
}
