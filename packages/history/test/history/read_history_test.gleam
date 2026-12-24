//// Behaviour of the slice with a fake store. No database needed.

import gleam/option.{None}
import history/domain.{Compacted, ResultRemoved, Said, ToolResult, User}
import history/ports
import history/read_history/handler
import history/support

pub fn every_event_is_returned_as_it_was_test() -> Nil {
  let events =
    support.numbered([
      Said(User("task")),
      support.reply(["a"]),
      Said(ToolResult("a", "content", None)),
      Compacted(ResultRemoved(3)),
    ])
  assert handler.handle(support.holding(events), "turn") == Ok(events)
}

pub fn refusals_are_typed_test() -> Nil {
  let handle = fn(error) { handler.handle(support.failing(error), "turn") }
  assert handle(ports.StoreUnavailable) == Error(handler.TryAgain)
  assert handle(ports.StoreDefect("x")) == Error(handler.Failed("x"))
  assert handler.handle(support.holding([]), "a b")
    == Error(handler.Rejected(domain.InvalidTurnId))
}
