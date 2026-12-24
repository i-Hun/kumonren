//// Behaviour of the slice with a fake store. No database needed.

import gleam/list
import history/domain
import history/ports
import history/show_text/handler
import history/support

fn add(turn_id: String, text: String) -> Result(Int, handler.Refusal) {
  handler.add(
    fn(turn_id, text) {
      assert #(turn_id, text) == #("turn", "часть 😀")
      Ok(7)
    },
    turn_id:,
    text:,
  )
}

pub fn a_part_gets_the_number_of_the_store_test() -> Nil {
  assert add("turn", "часть 😀") == Ok(7)
}

/// The fake would fail on them: none of these reaches the store.
pub fn what_cannot_be_stored_is_refused_before_the_store_test() -> Nil {
  assert add("", "text") == Error(handler.Rejected(domain.InvalidTurnId))
  assert add("turn", "") == Error(handler.Rejected(domain.EmptyText))
  assert add("turn", "a\u{0000}b")
    == Error(handler.Rejected(domain.NullCharacter))
}

pub fn the_range_reaches_the_store_as_it_is_test() -> Nil {
  let parts = [domain.TextPart(2, "b"), domain.TextPart(3, "c")]
  let store =
    ports.HistoryStore(..support.holding([]), text_parts: fn(turn_id, from, to) {
      assert #(turn_id, from, to) == #("turn", 2, 3)
      Ok(parts)
    })
  assert handler.read(store, turn_id: "turn", from: 2, to: 3) == Ok(parts)
}

pub fn a_range_without_a_part_is_refused_test() -> Nil {
  let read = fn(turn_id, from, to) {
    handler.read(support.holding([]), turn_id:, from:, to:)
  }
  assert read("a b", 1, 1) == Error(handler.Rejected(domain.InvalidTurnId))
  use #(from, to) <- list.each([#(0, 1), #(-1, 1), #(3, 2)])
  assert read("turn", from, to) == Error(handler.Rejected(domain.InvalidNumber))
}

pub fn store_failures_are_typed_test() -> Nil {
  use #(error, refusal) <- list.each([
    #(ports.StoreUnavailable, handler.TryAgain),
    #(ports.StoreDefect("x"), handler.Failed("x")),
  ])
  assert handler.add(fn(_, _) { Error(error) }, turn_id: "turn", text: "a")
    == Error(refusal)
  assert handler.read(support.failing(error), turn_id: "turn", from: 1, to: 1)
    == Error(refusal)
}
