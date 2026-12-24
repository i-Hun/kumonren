//// What a turn did and when, built from its records after it ended. Pure, and
//// without the names of any tracing system.

import agent_loop
import audit
import gleam/dict.{type Dict}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/order
import gleam/result
import gleam/string
import gleam/time/timestamp.{type Timestamp}
import history
import hub/reply_text
import hub/steps

/// `questions` are the messages of the person in this turn.
pub type Trace {
  Trace(
    turn_id: String,
    session_id: Option(String),
    started: Timestamp,
    ended: Timestamp,
    outcome: TurnOutcome,
    questions: List(String),
    model_calls: List(ModelCall),
    tool_calls: List(ToolCall),
  )
}

pub type TurnOutcome {
  Done
  Failed(code: String)
  Stopped
}

/// One request to a provider; each attempt is one of its own. `asked` is the
/// route, `reply` the text of the answer, if a person could read it as it came:
/// the reply of the comparison holds a private draft.
pub type ModelCall {
  ModelCall(
    request_id: String,
    asked: String,
    outcome: ModelOutcome,
    started: Timestamp,
    ended: Timestamp,
    reply: Option(String),
  )
}

pub type ModelOutcome {
  Answered(
    model: String,
    input_tokens: Int,
    output_tokens: Int,
    cost_micro: Int,
  )
  /// The money went back: the provider did no paid work.
  Released
  /// Nobody knows yet whether the provider did the work.
  UnknownPrice
}

/// `reply` is the number of the reply that made the call. With `call_id` it
/// names the call: the model may use an id again in a later reply. `name` is
/// none for a call that never started: the model may have made that name up.
pub type ToolCall {
  ToolCall(
    reply: Int,
    call_id: String,
    name: Option(String),
    arguments: String,
    outcome: ToolOutcome,
    started: Timestamp,
    ended: Timestamp,
  )
}

pub type ToolOutcome {
  Returned(content: String)
  /// It has a result and never started.
  Skipped(content: String)
  /// It started, and nobody knows what it did.
  OutcomeUnknown
  NotRun
}

pub type Problem {
  /// The journal has no final event.
  NotEnded
  /// An event of the history has no time.
  NoTime(sequence: Int)
  /// An event of the journal lacks a fact that every event of its kind has.
  NoFact(kind: String, name: String)
}

/// `late` is the money that became known after the end, `times` the times of
/// the events of the history by number.
pub fn build(
  turn_id: String,
  journal: List(audit.Recorded),
  late: List(audit.Recorded),
  recorded: List(history.Recorded),
  times: Dict(Int, Timestamp),
) -> Result(Trace, Problem) {
  use #(first, last) <- result.try(case journal, list.last(journal) {
    [first, ..], Ok(last) -> Ok(#(first, last))
    _, _ -> Error(NotEnded)
  })
  use outcome <- result.try(turn_outcome(last.event))
  let started = first.created_at
  let ended = not_before(last.created_at, started)
  let replies = replies(recorded, 1, [])
  use model_calls <- result.try(model_calls(
    journal,
    list.append(journal, late),
    ended,
    replies,
  ))
  use tool_calls <- result.map(
    list.try_map(replies, tool_calls(_, times, ended)),
  )
  Trace(
    turn_id:,
    session_id: option.from_result(steps.code(first.event, "session_id")),
    started:,
    ended:,
    outcome:,
    questions: list.filter_map(recorded, fn(item) {
      case item.event {
        history.Said(history.User(text)) -> Ok(text)
        history.Said(history.System(_))
        | history.Said(history.ModelReply(..))
        | history.Said(history.ToolResult(..))
        | history.Compacted(_)
        | history.CallStarted(_)
        | history.CallHeld(_) -> Error(Nil)
      }
    }),
    model_calls:,
    tool_calls: list.flatten(tool_calls),
  )
}

/// Whether the price of some request is not known. It may become known after
/// the end of the turn.
pub fn has_unknown_price(trace: Trace) -> Bool {
  list.any(trace.model_calls, fn(call) { call.outcome == UnknownPrice })
}

fn turn_outcome(event: audit.Event) -> Result(TurnOutcome, Problem) {
  case event.kind {
    "turn.done" -> Ok(Done)
    "turn.failed" -> fact(event, "code", steps.code) |> result.map(Failed)
    "turn.stopped" -> Ok(Stopped)
    _ -> Error(NotEnded)
  }
}

fn fact(
  event: audit.Event,
  name: String,
  read: fn(audit.Event, String) -> Result(a, Nil),
) -> Result(a, Problem) {
  read(event, name) |> result.replace_error(NoFact(event.kind, name))
}

fn number(event: audit.Event, name: String) -> Result(Int, Nil) {
  case dict.get(event.facts, name) {
    Ok(audit.Number(value)) -> Ok(value)
    Ok(audit.Code(_)) | Error(Nil) -> Error(Nil)
  }
}

fn not_before(time: Timestamp, start: Timestamp) -> Timestamp {
  case timestamp.compare(time, start) {
    order.Lt -> start
    order.Eq | order.Gt -> time
  }
}

fn model_calls(
  journal: List(audit.Recorded),
  money: List(audit.Recorded),
  turn_ended: Timestamp,
  replies: List(Reply),
) -> Result(List(ModelCall), Problem) {
  use ends <- result.try(
    list.filter(money, fn(item) {
      item.event.kind == "usage.settled" || item.event.kind == "usage.released"
    })
    |> list.try_map(fn(item) {
      use id <- result.try(fact(item.event, "request_id", steps.code))
      use outcome <- result.map(price(item.event))
      #(id, #(outcome, item.created_at))
    })
    |> result.map(dict.from_list),
  )
  let shown =
    list.filter(journal, fn(item) { item.event.kind == reply_text.kind })
    |> list.filter_map(fn(item) { steps.code(item.event, "request_id") })
  list.filter(journal, fn(item) { item.event.kind == "usage.reserved" })
  |> list.try_map(fn(item) {
    use id <- result.try(fact(item.event, "request_id", steps.code))
    use asked <- result.map(fact(item.event, "route", steps.code))
    let #(outcome, ended) =
      dict.get(ends, id) |> result.unwrap(#(UnknownPrice, turn_ended))
    ModelCall(
      request_id: id,
      asked:,
      outcome:,
      started: item.created_at,
      ended: not_before(ended, item.created_at),
      reply: case list.contains(shown, id) {
        True -> text_of_reply(id, outcome, replies)
        False -> None
      },
    )
  })
}

fn price(event: audit.Event) -> Result(ModelOutcome, Problem) {
  case event.kind {
    "usage.released" -> Ok(Released)
    _ -> {
      use model <- result.try(fact(event, "model_actual", steps.code))
      use input_tokens <- result.try(fact(event, "input_tokens", number))
      use output_tokens <- result.try(fact(event, "output_tokens", number))
      use cost_micro <- result.map(fact(event, "cost_micro", number))
      Answered(model:, input_tokens:, output_tokens:, cost_micro:)
    }
  }
}

/// Only an answered attempt of request N gave reply N.
fn text_of_reply(
  request_id: String,
  outcome: ModelOutcome,
  replies: List(Reply),
) -> Option(String) {
  case outcome, steps.reply_number(request_id) {
    Answered(..), Some(number) ->
      list.find(replies, fn(reply) { reply.number == number })
      |> result.map(fn(reply) { reply.text })
      |> option.from_result
    Answered(..), None | Released, _ | UnknownPrice, _ -> None
  }
}

/// A reply of the model and the events after it until the next one.
type Reply {
  Reply(
    number: Int,
    sequence: Int,
    text: String,
    calls: List(history.ToolCall),
    after: List(history.Recorded),
  )
}

fn replies(
  recorded: List(history.Recorded),
  number: Int,
  done: List(Reply),
) -> List(Reply) {
  case recorded {
    [] -> list.reverse(done)
    [
      history.Recorded(
        sequence,
        history.Said(history.ModelReply(text:, tool_calls:, ..)),
      ),
      ..rest
    ] -> {
      let #(after, rest) = list.split_while(rest, fn(item) { !is_reply(item) })
      let reply = Reply(number:, sequence:, text:, calls: tool_calls, after:)
      replies(rest, number + 1, [reply, ..done])
    }
    [_, ..rest] -> replies(rest, number, done)
  }
}

fn is_reply(item: history.Recorded) -> Bool {
  case item.event {
    history.Said(history.ModelReply(..)) -> True
    history.Said(history.System(_))
    | history.Said(history.User(_))
    | history.Said(history.ToolResult(..))
    | history.Compacted(_)
    | history.CallStarted(_)
    | history.CallHeld(_) -> False
  }
}

/// What the events after a reply say about one call. `start` and `at` are the
/// numbers of its last start and of its result.
type Mark {
  Untouched
  Started(start: Int)
  /// It waits for a person and did nothing.
  Held(start: Int)
  Finished(start: Option(Int), at: Int, content: String)
}

fn tool_calls(
  reply: Reply,
  times: Dict(Int, Timestamp),
  turn_ended: Timestamp,
) -> Result(List(ToolCall), Problem) {
  let time = fn(sequence) {
    dict.get(times, sequence) |> result.replace_error(NoTime(sequence))
  }
  use call <- list.try_map(reply.calls)
  let mark = mark(reply.after, call.id)
  use #(outcome, started, ended) <- result.map(case mark {
    Untouched ->
      time(reply.sequence) |> result.map(fn(at) { #(NotRun, at, at) })
    Held(start:) -> time(start) |> result.map(fn(at) { #(NotRun, at, at) })
    Started(start:) ->
      time(start) |> result.map(fn(at) { #(OutcomeUnknown, at, turn_ended) })
    Finished(start: None, at:, content:) ->
      time(at) |> result.map(fn(at) { #(Skipped(content), at, at) })
    Finished(start: Some(start), at:, content:) -> {
      use start <- result.try(time(start))
      use at <- result.map(time(at))
      case tells_nothing(content) {
        True -> #(OutcomeUnknown, start, at)
        False -> #(Returned(content), start, at)
      }
    }
  })
  ToolCall(
    reply: reply.number,
    call_id: call.id,
    name: option.map(last_start(mark), fn(_) { call.name }),
    arguments: call.arguments,
    outcome:,
    started:,
    ended: not_before(ended, started),
  )
}

/// The hub and the engine write such results for calls that they cannot tell
/// about. Those of `send` and of MCP tools begin alike.
fn tells_nothing(content: String) -> Bool {
  agent_loop.sandbox_outcome_unknown(content)
  || string.starts_with(content, "outcome unknown: ")
}

fn mark(after: List(history.Recorded), id: String) -> Mark {
  use mark, item <- list.fold_until(after, Untouched)
  case item.event {
    history.CallStarted(call_id:) if call_id == id ->
      list.Continue(Started(item.sequence))
    history.CallHeld(call_id:) if call_id == id ->
      list.Continue(case last_start(mark) {
        Some(start) -> Held(start)
        None -> Untouched
      })
    history.Said(history.ToolResult(call_id:, content:, ..)) if call_id == id ->
      list.Stop(Finished(last_start(mark), item.sequence, content))
    history.Said(history.System(_))
    | history.Said(history.User(_))
    | history.Said(history.ModelReply(..))
    | history.Said(history.ToolResult(..))
    | history.Compacted(_)
    | history.CallStarted(_)
    | history.CallHeld(_) -> list.Continue(mark)
  }
}

fn last_start(mark: Mark) -> Option(Int) {
  case mark {
    Untouched -> None
    Started(start:) | Held(start:) -> Some(start)
    Finished(start:, ..) -> start
  }
}

/// Input tokens, output tokens and microdollars of the answered requests.
pub fn totals(trace: Trace) -> #(Int, Int, Int) {
  use #(input, output, cost), call <- list.fold(trace.model_calls, #(0, 0, 0))
  case call.outcome {
    Answered(input_tokens:, output_tokens:, cost_micro:, ..) -> #(
      input + input_tokens,
      output + output_tokens,
      cost + cost_micro,
    )
    Released | UnknownPrice -> #(input, output, cost)
  }
}
