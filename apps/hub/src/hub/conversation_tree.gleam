//// What goes with a conversation when it is erased.

import delegation
import gleam/list
import gleam/result
import pog
import storage
import task_erasure

pub type Tree {
  /// All conversations, and the cards of the parts.
  Tree(sessions: List(String), cards: List(String))
}

/// The parts of its turns and, where this person ran the card of a part again,
/// the conversations of those runs. All of these may have parts of their own.
pub fn of(
  database: pog.Connection,
  session_id: String,
  person: String,
) -> Result(Tree, storage.Failure) {
  grow(database, [session_id], person)
}

fn grow(
  database: pog.Connection,
  known: List(String),
  person: String,
) -> Result(Tree, storage.Failure) {
  use parts <- result.try(delegation.parts_of(database, known))
  let #(cards, sessions) = list.unzip(parts)
  use runs <- result.try(own_runs(database, cards, person))
  let all = list.flatten([known, sessions, runs]) |> list.unique
  // A new run may have split its work too, a new part was read with its own.
  case list.all(runs, list.contains(list.append(known, sessions), _)) {
    True -> Ok(Tree(sessions: all, cards:))
    False -> grow(database, all, person)
  }
}

fn own_runs(
  database: pog.Connection,
  cards: List(String),
  person: String,
) -> Result(List(String), storage.Failure) {
  case cards {
    [] -> Ok([])
    _ -> task_erasure.own_runs(database, cards, person)
  }
}
