//// Slice: add one event, or a list of them, to the history of a turn, exactly
//// once.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import history/domain
import history/record_event/postgres.{type Receipt, type WriteResult}
import history/store.{type StoreError}
import pog.{type Connection} as _

/// The same key with the same event may be sent again.
pub type Command {
  Command(turn_id: String, request_key: String, event: domain.Event)
}

/// Why nothing was written.
pub type Refusal {
  Rejected(domain.Invalid)
  Refused(domain.Refusal)
  TryAgain
  Failed(detail: String)
}

/// Records the event, or finds that the same one is there already.
pub fn handle(
  database: Connection,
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
  postgres.record(database, entry) |> result.map_error(store_refusal)
}

/// Each event has the request key of the list and its place in it, so a repeat
/// of the list finds all of them. The caller rolls back on any refusal.
pub fn handle_all(
  transaction: Connection,
  turn_id: String,
  request_key: String,
  events: List(domain.Event),
  replay: Option(String),
) -> Result(WriteResult, Refusal) {
  use <- bool.guard(
    replay != None && events == [],
    Error(Rejected(domain.InvalidNumber)),
  )
  let first =
    option.map(replay, fn(input) {
      domain.Member(request_key, 1, list.length(events), Some(input))
    })
  use entries <- result.try(
    list.index_map(events, fn(event, index) {
      let request_key = domain.batch_event_key(request_key, index)
      let member = case first {
        None -> None
        Some(_) if index == 0 -> first
        Some(member) ->
          Some(domain.Member(..member, position: index + 1, replay: None))
      }
      domain.marked_entry(turn_id:, request_key:, event:, member:)
    })
    |> result.all
    |> result.map_error(Rejected),
  )
  postgres.append_all(transaction, turn_id, entries)
  |> result.map_error(store_refusal)
}

fn store_refusal(error: StoreError) -> Refusal {
  case error {
    store.StoreRefused(refusal) -> Refused(refusal)
    store.StoreUnavailable -> TryAgain
    store.StoreDefect(detail:) -> Failed(detail)
  }
}
