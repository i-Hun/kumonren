//// Slice: keep the text of a reply in parts while the model writes it, and
//// read them again. The parts serve only a person who watches the turn.

import gleam/bool
import gleam/result
import history/domain.{type TextPart}
import history/show_text/postgres
import history/store.{type StoreError}
import pog.{type Connection} as _

/// Why no part was added or read.
pub type Refusal {
  Rejected(domain.Invalid)
  TryAgain
  Failed(detail: String)
}

/// Stores the text under the next number of the turn.
pub fn add(
  transaction: Connection,
  turn_id turn_id: String,
  text text: String,
) -> Result(Int, Refusal) {
  use _ <- result.try(
    domain.check_turn_id(turn_id) |> result.map_error(Rejected),
  )
  use _ <- result.try(
    domain.check_part_text(text) |> result.map_error(Rejected),
  )
  postgres.append(transaction, turn_id, text) |> result.map_error(store_refusal)
}

/// The stored parts from one number to another, both included. A deleted part
/// is missing from the list.
pub fn read(
  database: Connection,
  turn_id turn_id: String,
  from from: Int,
  to to: Int,
) -> Result(List(TextPart), Refusal) {
  use _ <- result.try(
    domain.check_turn_id(turn_id) |> result.map_error(Rejected),
  )
  use <- bool.guard(
    from < 1 || to < from,
    Error(Rejected(domain.InvalidNumber)),
  )
  postgres.read(database, turn_id, from, to) |> result.map_error(store_refusal)
}

fn store_refusal(error: StoreError) -> Refusal {
  case error {
    store.StoreUnavailable -> TryAgain
    store.StoreDefect(detail:) -> Failed(detail)
    store.StoreRefused(_) -> Failed("a part of a text was refused")
  }
}
