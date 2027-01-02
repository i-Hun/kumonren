//// Slice: read the full history of a turn. No checkpoint changes it.

import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/set.{type Set}
import history/domain
import history/read_history/postgres
import history/store.{type StoreError}
import pog.{type Connection} as _

/// Why nothing was read. A history that contradicts itself is `Failed`.
pub type Refusal {
  Rejected(domain.Invalid)
  TryAgain
  Failed(detail: String)
}

/// Every event in order. An unknown turn has none.
pub fn handle(
  database: Connection,
  turn_id turn_id: String,
) -> Result(List(domain.Recorded), Refusal) {
  use _ <- result.try(check_turn(turn_id))
  postgres.read(database, turn_id) |> result.map_error(store_refusal)
}

pub fn started_tools(
  transaction: Connection,
  turn_id: String,
) -> Result(List(#(domain.ToolCall, Int)), Refusal) {
  use _ <- result.try(check_turn(turn_id))
  postgres.started_tools(transaction, turn_id)
  |> result.map_error(store_refusal)
}

pub fn reported(
  database: Connection,
  turn_id: String,
  newest: Option(Int),
) -> Result(List(#(domain.Recorded, Option(String))), Refusal) {
  use _ <- result.try(check_turn(turn_id))
  postgres.reported(database, turn_id, newest)
  |> result.map_error(store_refusal)
}

pub fn opening(
  database: Connection,
  turn_id: String,
) -> Result(Option(String), Refusal) {
  use _ <- result.try(check_turn(turn_id))
  postgres.opening(database, turn_id) |> result.map_error(store_refusal)
}

fn check_turn(turn_id: String) -> Result(Nil, Refusal) {
  domain.check_turn_id(turn_id) |> result.map_error(Rejected)
}

/// The events of one write. `replay` is the text that was recorded with the
/// first of them.
pub type Batch {
  Batch(replay: String, events: List(domain.Event))
}

/// The events of a turn, each with its place in its batch.
pub type Rows =
  List(#(domain.Recorded, domain.Member))

/// Refuses a history with a gap, a mixed batch or an event outside of one: a
/// replay must not guess.
pub fn batches(
  database: Connection,
  turn_id: String,
) -> Result(List(Batch), Refusal) {
  use _ <- result.try(check_turn(turn_id))
  use rows <- result.try(
    postgres.members(database, turn_id) |> result.map_error(store_refusal),
  )
  group(rows, 1, set.new(), [])
}

fn group(
  rows: Rows,
  sequence: Int,
  seen: Set(String),
  batches: List(Batch),
) -> Result(List(Batch), Refusal) {
  case rows {
    [] if sequence > 1 -> Ok(list.reverse(batches))
    [#(_, domain.Member(key, 1, size, Some(replay)) as first), ..]
      if size > 0 && key != ""
    -> {
      use <- bool.lazy_guard(set.contains(seen, key), fn() { invalid(sequence) })
      use #(events, rest) <- result.try(take(rows, sequence, first, []))
      group(rest, sequence + size, set.insert(seen, key), [
        Batch(replay, events),
        ..batches
      ])
    }
    _ -> invalid(sequence)
  }
}

fn take(
  rows: Rows,
  sequence: Int,
  expected: domain.Member,
  events: List(domain.Event),
) -> Result(#(List(domain.Event), Rows), Refusal) {
  case rows {
    [#(domain.Recorded(number, event), member), ..rest]
      if number == sequence && member == expected
    -> {
      use <- bool.lazy_guard(!supported(event), fn() { invalid(sequence) })
      let events = [event, ..events]
      case member.position == member.size {
        True -> Ok(#(list.reverse(events), rest))
        False -> {
          let next =
            domain.Member(..member, position: member.position + 1, replay: None)
          take(rest, sequence + 1, next, events)
        }
      }
    }
    _ -> invalid(sequence)
  }
}

fn supported(event: domain.Event) -> Bool {
  case event {
    domain.Compacted(_) | domain.CallHeld(_) -> False
    domain.Said(_) | domain.CallStarted(_) -> True
  }
}

fn invalid(sequence: Int) -> Result(a, Refusal) {
  Error(Failed("invalid replay batch at event " <> int.to_string(sequence)))
}

pub fn store_refusal(error: StoreError) -> Refusal {
  case error {
    store.StoreUnavailable -> TryAgain
    store.StoreDefect(detail:) -> Failed(detail)
    store.StoreRefused(_) -> Failed("a read was refused")
  }
}
