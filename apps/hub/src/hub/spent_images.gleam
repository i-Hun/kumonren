//// Images of turns that are over. No other turn can name them, so nobody can see
//// them any more (ADR-0074).

import gleam/bool
import gleam/int
import gleam/list
import gleam/result
import gleam/string
import images
import pog
import sessions

/// Why some images are still there.
pub type Failure {
  ImagesFailed(images.Refusal)
  TurnNotRead(sessions.Refusal)
}

/// For the log and the record of the job.
pub fn failure_to_string(failure: Failure) -> String {
  case failure {
    ImagesFailed(refusal) -> string.inspect(refusal)
    TurnNotRead(error) -> string.inspect(error)
  }
}

/// Returns how many images are gone.
pub fn remove(db: pog.Connection) -> Result(Int, Failure) {
  use turns <- result.try(images.turns(db) |> result.map_error(ImagesFailed))
  // One bad record must not keep the images of the turns after it.
  let #(removed, failed) = list.map(turns, remove_of(db, _)) |> result.partition
  case list.last(failed) {
    Error(Nil) -> Ok(int.sum(removed))
    Ok(first) -> Error(first)
  }
}

fn remove_of(db: pog.Connection, turn_id: String) -> Result(Int, Failure) {
  use over <- result.try(is_over(db, turn_id))
  use <- bool.guard(!over, Ok(0))
  images.forget(db, turn_id:) |> result.map_error(ImagesFailed)
}

/// A turn never starts again after its end.
fn is_over(db: pog.Connection, turn_id: String) -> Result(Bool, Failure) {
  let found = sessions.read_turn(db, turn_id:)
  // No turn, so nobody can name its images.
  use <- bool.guard(found == Error(sessions.UnknownTurn), Ok(True))
  use state <- result.map(found |> result.map_error(TurnNotRead))
  case state {
    sessions.Running | sessions.Waiting | sessions.Stopping -> False
    sessions.Stopped | sessions.Done(..) | sessions.Failed(..) -> True
  }
}
