//// Behaviour of the slice with a fake store. No database needed.

import gleam/option.{type Option, None, Some}
import gleam/string
import history
import history/domain.{ModelReply, Said, ToolCall, ToolResult, User}
import history/planner.{Fits, Limits, Summarize, TooLarge}
import history/ports
import history/prepare_context/handler.{Command}
import history/support

const command =
  Command(
    "turn",
    Limits(1000, 1000, 0, 1000, None, None, force: False, compact: None),
    None,
    [],
    [],
  )

pub fn the_context_fits_test() -> Nil {
  let events = support.numbered([Said(User("task"))])
  let assert Ok(Fits(messages: [User("task")], ..)) =
    handler.handle(support.holding(events), command)
  Nil
}

pub fn a_session_cut_follows_exchange_order_but_reports_the_original_sequence_test() -> Nil {
  let store = support.holding(support.numbered([Said(User("task"))]))
  let answer = string.repeat("x", 650)
  let first = #(7, ["first"], answer)
  let next = #(2, ["next"], answer)
  let assert Ok(Summarize(through:, source:, ..)) =
    handler.handle(store, Command(..command, exchanges: [first, next]))
  assert through == -7
  assert source == [User("first"), ModelReply(answer, "", [])]
}

pub fn an_overflow_is_an_outcome_test() -> Nil {
  let large = Said(User(string.repeat("x", 9000)))
  let assert Ok(TooLarge(limit: 1000, ..)) =
    handler.handle(support.holding(support.numbered([large])), command)
  let step = Said(ToolResult("a", string.repeat("x", 900), None))
  let events =
    support.numbered([
      Said(User("task")),
      support.reply(["a"]),
      step,
      support.reply(["a"]),
      step,
      support.reply(["a"]),
      step,
      support.reply(["a"]),
      step,
    ])
  let assert Ok(Summarize(..)) =
    handler.handle(
      support.holding(events),
      Command(
        ..command,
        limits: Limits(
          3000,
          1000,
          0,
          3000,
          None,
          None,
          force: False,
          compact: None,
        ),
      ),
    )
  Nil
}

/// The reasoning goes back to the model, so it takes room in the request:
/// `,"reasoning_content":""` is 23 bytes, and two quotes take two more.
pub fn the_estimate_grows_with_the_reasoning_test() -> Nil {
  let tokens = fn(reasoning) {
    let step = [
      Said(ModelReply("", reasoning, [ToolCall("a", "atlas.read", "{}")])),
      Said(ToolResult("a", "A", None)),
    ]
    let events = support.holding(support.numbered([Said(User("task")), ..step]))
    let assert Ok(Fits(tokens:, ..)) = handler.handle(events, command)
    tokens
  }
  assert tokens("say \"yes\"") - tokens("") == 23 + 9 + 2
}

pub fn a_reply_without_its_results_is_not_sent_test() -> Nil {
  let events = support.numbered([Said(User("task")), support.reply(["a"])])
  assert handler.handle(support.holding(events), command)
    == Error(handler.CallsOpen)
}

pub fn refusals_are_typed_test() -> Nil {
  let handle = fn(error) { handler.handle(support.failing(error), command) }
  assert handle(ports.StoreUnavailable) == Error(handler.TryAgain)
  assert handle(ports.StoreDefect("x")) == Error(handler.Failed("x"))
  assert handler.handle(support.holding([]), Command(..command, turn_id: ""))
    == Error(handler.Rejected(domain.InvalidTurnId))
  assert handler.handle(
      support.holding([]),
      Command(
        ..command,
        limits: Limits(0, 1, 0, 0, None, None, force: False, compact: None),
      ),
    )
    == Error(handler.Rejected(domain.InvalidNumber))
}

fn prepare(
  events: List(domain.Recorded),
  summary: Option(String),
  said: List(String),
  exchanges: List(#(Int, List(String), String)),
  force: Bool,
) -> history.Context {
  let assert Ok(plan) =
    history.prepare_context(
      support.holding(events),
      turn_id: "turn",
      summary:,
      said:,
      exchanges:,
      input_tokens: 50_000,
      full_tokens: 100_000,
      result_bytes: 10_000,
      image_tokens: 0,
      density: Some(history.Density(1000, 4000)),
      summary_input: None,
      force:,
      compact: None,
    )
  plan
}

pub fn forced_session_cut_keeps_words_by_the_full_budget_and_leaves_another_cut_test() -> Nil {
  let events = support.numbered([Said(User("task"))])
  // More than a quarter of the early limit, less than a quarter of the full one.
  let earlier = string.repeat("Do not publish. ", 1000)
  let answer = string.repeat("a", 5000)
  let first = #(7, ["first", "correction"], answer)
  let next = #(2, ["next"], answer)
  let plan = prepare(events, Some("past"), [earlier], [first, next], _)
  let assert history.Ready(tokens: before, ..) = plan(False)
  let assert history.Summarize(-7, source, tokens, bytes) = plan(True)
  assert source
    == [
      history.User(earlier),
      history.User("Summary of the earlier work:\npast"),
      history.User("first"),
      history.User("correction"),
      history.ModelReply(answer, "", []),
    ]
  assert tokens > 1
  let replan = prepare(
    events,
    Some(string.repeat("s", bytes)),
    [earlier, "first", "correction"],
    [next],
    _,
  )
  let assert history.Ready(
    [
      history.User(retained),
      history.User("first"),
      history.User("correction"),
      ..
    ],
    after,
  ) = replan(False)
  assert retained == earlier
  assert after < before
  let assert history.Summarize(through: -2, ..) = replan(True)
  Nil
}

pub fn forced_turn_cut_keeps_the_latest_step_and_uses_evidence_at_the_cut_test() -> Nil {
  let original = string.repeat("r", 5000)
  let events =
    support.numbered([
      Said(domain.System("rules")),
      Said(User("task")),
      Said(ModelReply("ok", "", [])),
      Said(User("do not publish")),
      support.reply(["a", "b"]),
      Said(ToolResult("a", original, None)),
      Said(ToolResult("b", "B", None)),
      support.reply(["c"]),
      Said(ToolResult("c", "C", None)),
      domain.Compacted(domain.ResultRetold(6, "later")),
    ])
  let assert history.Ready(tokens: before, ..) =
    prepare(events, None, [], [], False)
  let assert history.Summarize(7, source, _, bytes) =
    prepare(events, None, [], [], True)
  let assert [
    history.ModelReply("ok", "", []),
    history.User("do not publish"),
    history.ModelReply(
      tool_calls: [history.ToolCall(id: "a", ..), history.ToolCall(id: "b", ..)],
      ..,
    ),
    history.ToolResult("a", text, None),
    history.ToolResult("b", "B", None),
  ] = source
  assert text == original
  let checkpoint =
    domain.Compacted(domain.Summarized(7, string.repeat("s", bytes)))
  let assert history.Ready(
    [
      history.System("rules"),
      history.User("task"),
      history.User("do not publish"),
      history.User(_),
      history.ModelReply(tool_calls: [history.ToolCall(id: "c", ..)], ..),
      history.ToolResult("c", "C", None),
    ],
    after,
  ) = prepare(support.add(events, checkpoint), None, [], [], False)
  assert after < before
}

pub fn force_refuses_an_irreducible_copy_instead_of_dropping_the_persons_words_test() -> Nil {
  let events =
    support.numbered([
      Said(User("task")),
      support.reply(["a"]),
      Said(ToolResult("a", "latest", None)),
    ])
  let assert history.TooLarge(..) = prepare(events, None, [], [], True)
  // The answer costs less than a summary prefix. Dropping the question
  // would make the exchange look reducible, but the question must stay.
  let exchange = #(1, [string.repeat("q", 4000)], "ok")
  let forced =
    Command(
      ..command,
      limits: Limits(
        50_000,
        1000,
        0,
        50_000,
        None,
        None,
        force: True,
        compact: None,
      ),
      exchanges: [exchange],
    )
  let assert Ok(TooLarge(..)) = handler.handle(support.holding(events), forced)
  Nil
}
