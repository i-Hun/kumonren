//// Slice: add one event, or a list of them, to the history of a turn, exactly
//// once.

import gleam/int
import gleam/list
import gleam/result
import history/domain
import history/ports.{type HistoryStore, type Receipt}

pub type Command {
  Command(turn_id: String, request_key: String, event: domain.Event)
}

pub type Refusal {
  Rejected(domain.Invalid)
  Refused(domain.Refusal)
  TryAgain
  Failed(detail: String)
}

pub fn handle(
  store: HistoryStore,
  command: Command,
) -> Result(Receipt, Refusal) {
  use entry <- result.try(
    domain.entry(
      turn_id: command.turn_id,
      request_key: command.request_key,
      event: command.event,
    )
    |> result.map_error(Rejected),
  )
  store.record(entry) |> result.map_error(store_refusal)
}

pub fn event_key(request_key: String, index: Int) -> String {
  request_key <> "-" <> int.to_string(index + 1)
}

/// `append` stores every entry or none. Each event has the request key of the
/// list and its place in it, so a repeat of the list finds all of them.
pub fn handle_all(
  append: fn(List(domain.Entry)) -> Result(List(Receipt), ports.StoreError),
  turn_id: String,
  request_key: String,
  events: List(domain.Event),
) -> Result(List(Receipt), Refusal) {
  use entries <- result.try(
    list.index_map(events, fn(event, index) {
      let request_key = event_key(request_key, index)
      domain.entry(turn_id:, request_key:, event:)
    })
    |> result.all
    |> result.map_error(Rejected),
  )
  use receipts <- result.try(append(entries) |> result.map_error(store_refusal))
  let #(new, known) = list.partition(receipts, is_new)
  case new, known {
    [_, ..], [_, ..] -> Error(Refused(domain.RequestKeyReused))
    _, _ -> Ok(receipts)
  }
}

fn is_new(receipt: Receipt) -> Bool {
  case receipt {
    ports.Added(_) -> True
    ports.AlreadyThere(_) -> False
  }
}

fn store_refusal(error: ports.StoreError) -> Refusal {
  case error {
    ports.StoreRefused(refusal) -> Refused(refusal)
    ports.StoreUnavailable -> TryAgain
    ports.StoreDefect(detail:) -> Failed(detail)
  }
}
