//// Behaviour of the slice with a fake store. No database needed.

import gleam/option.{None}
import gleam/string
import history/domain.{ModelReply, Said, ToolCall, ToolResult, User}
import history/planner.{Fits, Limits, Summarize, TooLarge}
import history/ports
import history/prepare_context/handler.{Command}
import history/support.{holding, numbered, reply}

const command = Command("turn", Limits(1000, 1000, 0), None, [])

pub fn the_context_fits_test() {
  let events = numbered([Said(User("task"))])
  let assert Ok(Fits(messages: [User("task")], ..)) =
    handler.handle(holding(events), command)
}

pub fn an_overflow_is_an_outcome_test() {
  let large = Said(User(string.repeat("x", 9000)))
  let assert Ok(TooLarge(limit: 1000, ..)) =
    handler.handle(holding(numbered([large])), command)
  let step = Said(ToolResult("a", string.repeat("x", 900), None))
  let events =
    numbered([
      Said(User("task")),
      reply(["a"]),
      step,
      reply(["a"]),
      step,
      reply(["a"]),
      step,
      reply(["a"]),
      step,
    ])
  let assert Ok(Summarize(..)) =
    handler.handle(
      holding(events),
      Command(..command, limits: Limits(3000, 1000, 0)),
    )
}

/// The reasoning goes back to the model, so it takes room in the request:
/// `,"reasoning_content":""` is 23 bytes, and two quotes take two more.
pub fn the_estimate_grows_with_the_reasoning_test() {
  let tokens = fn(reasoning) {
    let step = [
      Said(ModelReply("", reasoning, [ToolCall("a", "atlas.read", "{}")])),
      Said(ToolResult("a", "A", None)),
    ]
    let events = holding(numbered([Said(User("task")), ..step]))
    let assert Ok(Fits(tokens:, ..)) = handler.handle(events, command)
    tokens
  }
  assert tokens("say \"yes\"") - tokens("") == 23 + 9 + 2
}

pub fn a_reply_without_its_results_is_not_sent_test() {
  let events = numbered([Said(User("task")), reply(["a"])])
  assert handler.handle(holding(events), command) == Error(handler.CallsOpen)
}

pub fn refusals_are_typed_test() {
  let handle = fn(error) { handler.handle(support.failing(error), command) }
  assert handle(ports.StoreUnavailable) == Error(handler.TryAgain)
  assert handle(ports.StoreDefect("x")) == Error(handler.Failed("x"))
  assert handler.handle(holding([]), Command(..command, turn_id: ""))
    == Error(handler.Rejected(domain.InvalidTurnId))
  assert handler.handle(
      holding([]),
      Command(..command, limits: Limits(0, 1, 0)),
    )
    == Error(handler.Rejected(domain.InvalidNumber))
}
