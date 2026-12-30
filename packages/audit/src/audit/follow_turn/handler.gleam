//// Slice: read the events of a turn after a number, page by page to its end.

import audit/domain
import audit/follow_turn/postgres.{type ReadError, type Tail}
import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import pog.{type Connection} as _

/// A reader holds at most this many events.
pub const page_limit = 100

/// `after` is the last number that the reader has, 0 at the start.
pub type Command {
  Command(turn_id: String, after: Int)
}

/// The next events and what to do after them.
pub type Page {
  Page(events: List(domain.Recorded), next: Next)
}

/// What the reader does after this page.
pub type Next {
  /// More events are already stored.
  ReadOn(after: Int)
  /// The reader has every stored event, and the turn still runs.
  Wait(after: Int)
  /// The reader has the final event.
  Ended
}

/// Why there is no page.
pub type Refusal {
  UnknownTurn
  /// No event of this turn has this number.
  UnknownSequence
  TryAgain
  Failed(detail: String)
}

/// At most `page_limit` events, without a gap after `after`.
pub fn handle(database: Connection, command: Command) -> Result(Page, Refusal) {
  let Command(turn_id:, after:) = command
  use <- bool.guard(after < 0, Error(UnknownSequence))
  page(after, postgres.read_after(database, turn_id, after, page_limit))
}

pub fn page(
  after: Int,
  snapshot: Result(Option(Tail), ReadError),
) -> Result(Page, Refusal) {
  use tail <- result.try(result.map_error(snapshot, refusal))
  case tail {
    None -> Error(UnknownTurn)
    // Waiting here would skip the events up to that number without a word.
    Some(tail) if after > tail.last_sequence -> Error(UnknownSequence)
    Some(tail) -> next_page(tail, after)
  }
}

/// The event that opened a turn.
pub fn first(
  database: Connection,
  turn_id: String,
) -> Result(domain.Recorded, Refusal) {
  opening(postgres.first(database, turn_id))
}

pub fn opening(
  event: Result(Option(domain.Recorded), ReadError),
) -> Result(domain.Recorded, Refusal) {
  use first <- result.try(result.map_error(event, refusal))
  option.to_result(first, UnknownTurn)
}

fn next_page(tail: Tail, after: Int) -> Result(Page, Refusal) {
  let reached = case list.last(tail.events) {
    Ok(event) -> event.sequence
    Error(Nil) -> after
  }
  let end = option.unwrap(tail.final_sequence, tail.last_sequence)
  case tail.final_sequence, reached < end, tail.events {
    // `ReadOn` would repeat the same read forever.
    _, True, [] -> Error(Failed("the journal misses an event"))
    _, True, _ -> Ok(Page(tail.events, ReadOn(reached)))
    Some(_), False, _ -> Ok(Page(tail.events, Ended))
    None, False, _ -> Ok(Page(tail.events, Wait(reached)))
  }
}

fn refusal(error: ReadError) -> Refusal {
  case error {
    postgres.JournalUnavailable -> TryAgain
    postgres.JournalDefect(detail:) -> Failed(detail)
  }
}
