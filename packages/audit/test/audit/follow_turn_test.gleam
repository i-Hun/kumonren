//// Pagination decisions given the journal's snapshot.

import audit/domain
import audit/follow_turn/handler.{Command, Ended, Page, ReadOn, Wait}
import audit/follow_turn/postgres
import gleam/dict
import gleam/erlang/process
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/time/timestamp
import pog

fn event(sequence: Int) -> domain.Recorded {
  let assert Ok(event) = domain.event("t-1", "step", dict.new())
  domain.Recorded(sequence:, event:, created_at: timestamp.unix_epoch)
}

fn tail(
  sequences: List(Int),
  last_sequence: Int,
  final_sequence: Option(Int),
) -> Result(Option(postgres.Tail), postgres.ReadError) {
  Ok(
    Some(postgres.Tail(
      events: list.map(sequences, event),
      last_sequence:,
      final_sequence:,
    )),
  )
}

pub fn a_running_turn_is_followed_from_its_last_event_test() -> Nil {
  assert handler.page(1, tail([2, 3], 3, None))
    == Ok(Page([event(2), event(3)], Wait(3)))
  assert handler.page(3, tail([], 3, None)) == Ok(Page([], Wait(3)))
}

pub fn a_full_page_reads_on_test() -> Nil {
  assert handler.page(0, tail([1, 2], 5, None))
    == Ok(Page([event(1), event(2)], ReadOn(2)))
  assert handler.page(0, tail([1, 2], 5, Some(3)))
    == Ok(Page([event(1), event(2)], ReadOn(2)))
}

pub fn the_final_event_ends_the_reading_test() -> Nil {
  assert handler.page(1, tail([2], 2, Some(2))) == Ok(Page([event(2)], Ended))
  assert handler.page(2, tail([], 2, Some(2))) == Ok(Page([], Ended))
  // A late money event has the number 3; it is not a reason to go on.
  assert handler.page(1, tail([2], 3, Some(2))) == Ok(Page([event(2)], Ended))
}

pub fn a_number_that_no_event_has_is_refused_test() -> Nil {
  assert handler.page(4, tail([], 3, None)) == Error(handler.UnknownSequence)
  let database = pog.named_connection(process.new_name("no_audit_pool"))
  assert handler.handle(database, Command(turn_id: "t-1", after: -1))
    == Error(handler.UnknownSequence)
}

pub fn a_missing_event_is_a_defect_and_not_a_loop_test() -> Nil {
  assert handler.page(1, tail([], 3, None))
    == Error(handler.Failed("the journal misses an event"))
}

pub fn failures_of_the_journal_are_typed_test() -> Nil {
  assert handler.page(0, Ok(None)) == Error(handler.UnknownTurn)
  assert handler.page(0, Error(postgres.JournalUnavailable))
    == Error(handler.TryAgain)
  assert handler.page(0, Error(postgres.JournalDefect("relation is missing")))
    == Error(handler.Failed("relation is missing"))
}

pub fn the_first_event_or_an_unknown_turn_test() -> Nil {
  assert handler.opening(Ok(Some(event(1)))) == Ok(event(1))
  assert handler.opening(Ok(None)) == Error(handler.UnknownTurn)
  assert handler.opening(Error(postgres.JournalUnavailable))
    == Error(handler.TryAgain)
}
