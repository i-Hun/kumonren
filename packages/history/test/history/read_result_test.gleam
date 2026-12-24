//// Behaviour of the slice with a fake store. No database needed.

import gleam/option.{None, Some}
import history/domain.{type Recorded, Said, ToolResult, User}
import history/excerpt
import history/ports
import history/read_result/handler.{Command, Part}
import history/support
import qcheck

fn events(content: String) -> List(Recorded) {
  support.numbered([
    Said(User("task")),
    support.reply(["a"]),
    Said(ToolResult("a", content, None)),
  ])
}

const command = Command(turn_id: "turn", result: 3, offset: 0, bytes: 4)

pub fn a_result_is_read_in_parts_test() -> Nil {
  let store = support.holding(events("abcdef"))
  assert handler.handle(store, command) == Ok(Part("abcd", Some(4), 6))
  assert handler.handle(store, Command(..command, offset: 4))
    == Ok(Part("ef", None, 6))
  assert handler.handle(store, Command(..command, offset: 6))
    == Ok(Part("", None, 6))
}

pub fn a_wrong_position_is_refused_test() -> Nil {
  let store = support.holding(events("Жук"))
  let refused = Error(handler.Rejected(domain.InvalidNumber))
  assert handler.handle(store, Command(..command, offset: 1)) == refused
  assert handler.handle(store, Command(..command, offset: 7)) == refused
  assert handler.handle(store, Command(..command, offset: -1)) == refused
  assert handler.handle(store, Command(..command, bytes: 3)) == refused
}

pub fn only_a_result_is_read_test() -> Nil {
  let store = support.holding(events("abc"))
  assert handler.handle(store, Command(..command, result: 2))
    == Error(handler.UnknownResult)
  assert handler.handle(store, Command(..command, result: 9))
    == Error(handler.UnknownResult)
}

pub fn refusals_are_typed_test() -> Nil {
  let handle = fn(error) { handler.handle(support.failing(error), command) }
  assert handle(ports.StoreUnavailable) == Error(handler.TryAgain)
  assert handle(ports.StoreDefect("x")) == Error(handler.Failed("x"))
  assert handler.handle(support.holding([]), Command(..command, turn_id: ""))
    == Error(handler.Rejected(domain.InvalidTurnId))
}

pub fn the_parts_give_the_full_result_test() -> Nil {
  use #(content, bytes) <- qcheck.given(qcheck.tuple2(
    support.text(),
    qcheck.bounded_int(4, 300),
  ))
  assert join(support.holding(events(content)), 0, bytes, "") == content
}

fn join(
  store: ports.HistoryStore,
  offset: Int,
  bytes: Int,
  read: String,
) -> String {
  let assert Ok(part) =
    handler.handle(store, Command(..command, offset:, bytes:))
  assert excerpt.size(part.content) <= bytes
  let read = read <> part.content
  case part.next {
    Some(next) -> join(store, next, bytes, read)
    None -> read
  }
}
