//// What a trace says about a turn with synthetic records.

import audit
import gleam/dict
import gleam/list
import gleam/option.{None, Some}
import gleam/time/timestamp.{type Timestamp}
import history
import hub/send_reply
import hub/traces/synthetic
import hub/traces/trace.{
  Answered, Done, Failed, ModelCall, NotRun, OutcomeUnknown, Released, Returned,
  Skipped, Stopped, ToolCall, UnknownPrice,
}

fn build(
  journal: List(audit.Recorded),
  events: List(history.Event),
) -> trace.Trace {
  let assert Ok(built) = synthetic.build(journal, [], events)
  built
}

fn done(steps: List(audit.Recorded)) -> List(audit.Recorded) {
  list.flatten([
    [synthetic.opened()],
    steps,
    [synthetic.event(90, "turn.done", [])],
  ])
}

pub fn a_turn_has_its_times_outcome_session_and_questions_test() -> Nil {
  let built =
    build(done([]), [
      history.Said(history.System("rules")),
      history.Said(history.User("one")),
      history.Said(history.User("two")),
    ])
  assert built.turn_id == synthetic.turn_id
  assert built.session_id == Some("s-1")
  assert built.started == synthetic.at(0)
  assert built.ended == synthetic.at(90)
  assert built.outcome == Done
  assert built.questions == ["one", "two"]
  assert built.model_calls == []
  assert built.tool_calls == []
}

pub fn a_failed_and_a_stopped_turn_say_so_test() -> Nil {
  let failed =
    synthetic.event(9, "turn.failed", [#("code", audit.Code("no_budget"))])
  assert build([synthetic.opened(), failed], []).outcome == Failed("no_budget")
  let stopped =
    synthetic.event(9, "turn.stopped", [#("by", audit.Code("user"))])
  assert build([synthetic.opened(), stopped], []).outcome == Stopped
}

pub fn records_without_an_end_or_a_fact_make_no_trace_test() -> Nil {
  let build = fn(journal) { synthetic.build(journal, [], []) }
  assert build([]) == Error(trace.NotEnded)
  assert build([synthetic.opened()]) == Error(trace.NotEnded)
  assert build([synthetic.opened(), synthetic.event(9, "turn.failed", [])])
    == Error(trace.NoFact("turn.failed", "code"))
  assert build(done([synthetic.event(1, "usage.reserved", [])]))
    == Error(trace.NoFact("usage.reserved", "request_id"))
  let half =
    synthetic.event(2, "usage.settled", [#("request_id", audit.Code("r"))])
  assert build(done([synthetic.reserved(1, "r"), half]))
    == Error(trace.NoFact("usage.settled", "model_actual"))
}

pub fn an_event_without_a_time_makes_no_trace_test() -> Nil {
  assert trace.build(
      synthetic.turn_id,
      done([]),
      [],
      [history.Recorded(4, synthetic.called("done", ["a"]))],
      dict.new(),
    )
    == Error(trace.NoTime(4))
}

/// The first attempt was refused, so only the second one has the reply.
pub fn each_attempt_is_a_model_call_test() -> Nil {
  let first = synthetic.turn_id <> "/model-1"
  let second = first <> "/2"
  let third = synthetic.turn_id <> "/model-2"
  let built =
    build(
      done([
        synthetic.reserved(10, first),
        synthetic.released(11, first),
        synthetic.reserved(12, second),
        synthetic.shown(13, second),
        synthetic.answered(20, second),
        synthetic.reserved(30, third),
      ]),
      [synthetic.called("first", []), synthetic.called("second", [])],
    )
  assert built.model_calls
    == [
      ModelCall(
        first,
        "route-1",
        Released,
        synthetic.at(10),
        synthetic.at(11),
        None,
      ),
      ModelCall(
        second,
        "route-1",
        Answered("model-a", 100, 10, 120),
        synthetic.at(12),
        synthetic.at(20),
        Some("first"),
      ),
      ModelCall(
        third,
        "route-1",
        UnknownPrice,
        synthetic.at(30),
        synthetic.at(90),
        None,
      ),
    ]
  assert trace.totals(built) == #(100, 10, 120)
  assert trace.has_unknown_price(built)
}

pub fn money_after_the_end_settles_a_call_test() -> Nil {
  let id = synthetic.turn_id <> "/summary--1"
  let assert Ok(built) =
    synthetic.build(
      done([synthetic.reserved(10, id)]),
      [synthetic.late(95, id)],
      [],
    )
  let assert [call] = built.model_calls
  assert call.outcome == Answered("model-a", 100, 10, 120)
  assert call.ended == synthetic.at(95)
  // A summary is no reply of the turn.
  assert call.reply == None
  assert !trace.has_unknown_price(built)
}

/// Clocks may step back.
pub fn nothing_ends_before_it_starts_test() -> Nil {
  let built =
    build(
      [
        synthetic.event(50, "turn.opened", []),
        synthetic.event(40, "turn.done", []),
      ],
      [],
    )
  assert built.started == synthetic.at(50)
  assert built.ended == synthetic.at(50)
  let built =
    build(done([synthetic.reserved(10, "r"), synthetic.released(5, "r")]), [])
  let assert [call] = built.model_calls
  assert call.ended == synthetic.at(10)
}

pub fn a_refused_request_ends_when_its_money_went_back_test() -> Nil {
  let built =
    build(done([synthetic.reserved(10, "r"), synthetic.refused(12, "r")]), [])
  let assert [call] = built.model_calls
  assert call.outcome == Released
  assert call.ended == synthetic.at(12)
}

/// The history of these calls has event N at second 100 + N.
fn tool(
  events: List(history.Event),
) -> #(trace.ToolOutcome, Timestamp, Timestamp) {
  let built =
    synthetic.build(
      [synthetic.opened(), synthetic.event(200, "turn.done", [])],
      [],
      [synthetic.called("", ["a"]), ..events],
    )
  let assert Ok(built) = built
  let assert [ToolCall(reply: 1, call_id: "a", outcome:, started:, ended:, ..)] =
    built.tool_calls
  #(outcome, started, ended)
}

pub fn the_outcome_of_a_tool_call_test() -> Nil {
  let started = history.CallStarted("a")
  let held = history.CallHeld("a")
  let other = history.CallStarted("b")
  assert tool([started, synthetic.result("a", "R")])
    == #(Returned("R"), synthetic.at(102), synthetic.at(103))
  assert tool([other, synthetic.result("a", "no")])
    == #(Skipped("no"), synthetic.at(103), synthetic.at(103))
  assert tool([started, other])
    == #(OutcomeUnknown, synthetic.at(102), synthetic.at(200))
  assert tool([other]) == #(NotRun, synthetic.at(101), synthetic.at(101))
  assert tool([started, held])
    == #(NotRun, synthetic.at(102), synthetic.at(102))
  // It waited for a person: only the time after the wait is its own.
  assert tool([started, held, started, synthetic.result("a", "R")])
    == #(Returned("R"), synthetic.at(104), synthetic.at(105))
  assert tool([started, held, started])
    == #(OutcomeUnknown, synthetic.at(104), synthetic.at(200))
  // Another engine took the turn over and cannot tell about the call.
  let lost =
    "исход неизвестен: движок прервался во время вызова, повторно не выполнялся"
  // The hub sent the call and got no answer.
  use content <- list.each([lost, send_reply.unknown_text])
  assert tool([started, synthetic.result("a", content)])
    == #(OutcomeUnknown, synthetic.at(102), synthetic.at(103))
}

/// The reply of the comparison holds a private draft, and nobody sees it come.
pub fn a_reply_that_was_not_shown_is_left_out_test() -> Nil {
  let id = synthetic.turn_id <> "/model-1"
  let built =
    build(done([synthetic.reserved(1, id), synthetic.answered(2, id)]), [
      synthetic.called("{\"draft\":\"private\"}", []),
    ])
  let assert [call] = built.model_calls
  assert call.outcome == Answered("model-a", 100, 10, 120)
  assert call.reply == None
}

/// The model used the id again: each call has the events of its own reply.
pub fn a_call_id_may_come_back_in_a_later_reply_test() -> Nil {
  let built =
    build(done([]), [
      synthetic.called("", ["a"]),
      synthetic.called("", ["a", "b"]),
      history.CallStarted("a"),
      synthetic.result("a", "R"),
    ])
  let calls =
    list.map(built.tool_calls, fn(call) {
      #(call.reply, call.call_id, call.name, call.arguments, call.outcome)
    })
  assert calls
    == [
      #(1, "a", None, "{\"of\":\"a\"}", NotRun),
      #(2, "a", Some("tool.a"), "{\"of\":\"a\"}", Returned("R")),
      #(2, "b", None, "{\"of\":\"b\"}", NotRun),
    ]
}
