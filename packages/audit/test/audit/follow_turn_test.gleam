//// The follow slice with a fake journal.

import audit/domain
import audit/follow_turn/handler.{Command, Ended, Page, ReadOn, Wait}
import audit/ports
import gleam/dict
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/time/timestamp

fn event(sequence: Int) -> domain.Recorded {
  let assert Ok(event) = domain.event("t-1", "step", dict.new())
  domain.Recorded(sequence:, event:, created_at: timestamp.unix_epoch)
}

/// Also checks that the slice passes each value in its own place.
fn follow(
  after: Int,
  answer: Result(Option(ports.Tail), ports.ReadError),
) -> Result(handler.Page, handler.Refusal) {
  let journal =
    ports.Journal(
      read_after: fn(turn_id, number, limit) {
        assert #(turn_id, number, limit) == #("t-1", after, handler.page_limit)
        answer
      },
      first: fn(_) { panic as "a page needs no first event" },
    )
  handler.handle(journal, Command(turn_id: "t-1", after:))
}

fn tail(
  sequences: List(Int),
  last_sequence: Int,
  final_sequence: Option(Int),
) -> Result(Option(ports.Tail), ports.ReadError) {
  Ok(
    Some(ports.Tail(
      events: list.map(sequences, event),
      last_sequence:,
      final_sequence:,
    )),
  )
}

pub fn a_running_turn_is_followed_from_its_last_event_test() -> Nil {
  assert follow(1, tail([2, 3], 3, None))
    == Ok(Page([event(2), event(3)], Wait(3)))
  assert follow(3, tail([], 3, None)) == Ok(Page([], Wait(3)))
}

pub fn a_full_page_reads_on_test() -> Nil {
  assert follow(0, tail([1, 2], 5, None))
    == Ok(Page([event(1), event(2)], ReadOn(2)))
  assert follow(0, tail([1, 2], 5, Some(3)))
    == Ok(Page([event(1), event(2)], ReadOn(2)))
}

pub fn the_final_event_ends_the_reading_test() -> Nil {
  assert follow(1, tail([2], 2, Some(2))) == Ok(Page([event(2)], Ended))
  assert follow(2, tail([], 2, Some(2))) == Ok(Page([], Ended))
  // A late money event has the number 3; it is not a reason to go on.
  assert follow(1, tail([2], 3, Some(2))) == Ok(Page([event(2)], Ended))
}

pub fn a_number_that_no_event_has_is_refused_test() -> Nil {
  assert follow(4, tail([], 3, None)) == Error(handler.UnknownSequence)
  let never =
    ports.Journal(
      read_after: fn(_, _, _) { panic as "nothing to read" },
      first: fn(_) { panic as "nothing to read" },
    )
  assert handler.handle(never, Command(turn_id: "t-1", after: -1))
    == Error(handler.UnknownSequence)
}

pub fn a_missing_event_is_a_defect_and_not_a_loop_test() -> Nil {
  assert follow(1, tail([], 3, None))
    == Error(handler.Failed("the journal misses an event"))
}

pub fn failures_of_the_journal_are_typed_test() -> Nil {
  assert follow(0, Ok(None)) == Error(handler.UnknownTurn)
  assert follow(0, Error(ports.JournalUnavailable)) == Error(handler.TryAgain)
  assert follow(0, Error(ports.JournalDefect("relation is missing")))
    == Error(handler.Failed("relation is missing"))
}

pub fn the_first_event_or_an_unknown_turn_test() -> Nil {
  let first = fn(answer) {
    ports.Journal(
      read_after: fn(_, _, _) { panic as "one event is enough" },
      first: fn(turn_id) {
        assert turn_id == "t-1"
        answer
      },
    )
    |> handler.first("t-1")
  }
  assert first(Ok(Some(event(1)))) == Ok(event(1))
  assert first(Ok(None)) == Error(handler.UnknownTurn)
  assert first(Error(ports.JournalUnavailable)) == Error(handler.TryAgain)
}
