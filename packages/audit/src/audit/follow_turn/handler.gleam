//// Slice: read the events of a turn after a number, page by page to its end.

import audit/domain
import audit/ports.{type Journal, type Tail}
import gleam/bool
import gleam/list
import gleam/option.{None, Some}
import gleam/result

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
pub fn handle(journal: Journal, command: Command) -> Result(Page, Refusal) {
  let Command(turn_id:, after:) = command
  use <- bool.guard(after < 0, Error(UnknownSequence))
  use tail <- result.try(
    journal.read_after(turn_id, after, page_limit)
    |> result.map_error(refusal),
  )
  case tail {
    None -> Error(UnknownTurn)
    // Waiting here would skip the events up to that number without a word.
    Some(tail) if after > tail.last_sequence -> Error(UnknownSequence)
    Some(tail) -> page(tail, after)
  }
}

/// The event that opened a turn.
pub fn first(
  journal: Journal,
  turn_id: String,
) -> Result(domain.Recorded, Refusal) {
  use first <- result.try(journal.first(turn_id) |> result.map_error(refusal))
  option.to_result(first, UnknownTurn)
}

fn page(tail: Tail, after: Int) -> Result(Page, Refusal) {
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

fn refusal(error: ports.ReadError) -> Refusal {
  case error {
    ports.JournalUnavailable -> TryAgain
    ports.JournalDefect(detail:) -> Failed(detail)
  }
}
