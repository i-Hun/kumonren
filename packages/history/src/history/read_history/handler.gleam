//// Slice: read the full history of a turn. No checkpoint changes it.

import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/set.{type Set}
import history/domain
import history/ports.{type HistoryStore}

/// Why nothing was read. A history that contradicts itself is `Failed`.
pub type Refusal {
  Rejected(domain.Invalid)
  TryAgain
  Failed(detail: String)
}

/// Every event in order. An unknown turn has none.
pub fn handle(
  store: HistoryStore,
  turn_id turn_id: String,
) -> Result(List(domain.Recorded), Refusal) {
  fetch(store.read, turn_id)
}

/// Any read of one turn by its id.
pub fn fetch(
  read: fn(String) -> Result(a, ports.StoreError),
  turn_id: String,
) -> Result(a, Refusal) {
  use _ <- result.try(
    domain.check_turn_id(turn_id) |> result.map_error(Rejected),
  )
  read(turn_id) |> result.map_error(store_refusal)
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
  read: fn(String) -> Result(Rows, ports.StoreError),
  turn_id: String,
) -> Result(List(Batch), Refusal) {
  use rows <- result.try(fetch(read, turn_id))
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

fn store_refusal(error: ports.StoreError) -> Refusal {
  case error {
    ports.StoreUnavailable -> TryAgain
    ports.StoreDefect(detail:) -> Failed(detail)
    ports.StoreRefused(_) -> Failed("a read was refused")
  }
}
