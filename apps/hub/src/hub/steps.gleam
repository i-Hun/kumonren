//// What the agent did in a turn, from the journal and the history. The journal
//// gives the order of model calls, document reads and approvals. The history
//// gives the tool calls of each reply. Nothing here holds a text of a call: a
//// long turn has thousands, and a reader takes them by the page.

import audit
import gleam/dict.{type Dict}
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import model_routes
import turn_calls
import turn_journals

/// What became of a model request. `asked` is the model of the route, `model`
/// the one that answered.
pub type ModelOutcome {
  Answered(model: String)
  NoAnswerYet(asked: String)
  AnswerUnknown(asked: String)
  NotSent(asked: String)
  /// The provider surely billed nothing.
  Refused(asked: String)
}

/// What became of a tool call.
pub type ToolOutcome {
  /// The result is this event of the history.
  Returned(result: Int)
  /// The turn goes on and the call has started.
  StartedNoResult
  /// The turn goes on and nothing is recorded after the request.
  NoResultYet
  /// The call waits for a person and did nothing.
  Held
  /// It has started, so it may have run.
  OutcomeUnknown
  NoResult
}

/// One thing that the agent did, or that a person did for it.
pub type Step {
  /// `spare`: not the model of the turn, but one that may stand in for it.
  ModelCall(outcome: ModelOutcome, spare: Bool)
  /// `reply` and `place` name the call in `turn_calls`.
  ToolCall(reply: Int, place: Int, outcome: ToolOutcome)
  DocumentRead(name: String)
  Approval(kind: ApprovalKind, tool: String, person: Option(String))
}

/// What happened to a question.
pub type ApprovalKind {
  Asked
  Approved
  Denied
  Used
  Cancelled
}

/// How far the journal and the history of a turn were read.
pub type Position {
  Position(journal: Int, history: Int)
}

/// A step, its number in the turn from 1, and the event that last changed it.
/// Later steps never change the number.
pub type Numbered {
  Numbered(number: Int, changed: Position, step: Step)
}

/// What a reader has: the steps up to `number`, as they were at `position`.
/// Within the pages of changes the first of them are newer already.
pub type Cursor {
  Cursor(number: Int, position: Position, renewed: Option(Renewed))
}

/// The steps up to `number` are as they were at `position`.
pub type Renewed {
  Renewed(number: Int, position: Position)
}

pub const start = Cursor(0, Position(0, 0), None)

/// The events that are a step each, as `event_step` reads them.
pub const step_kinds = [
  "usage.reserved", "tool.read", "approval.requested", "approval.approved",
  "approval.denied", "approval.used", "approval.cancelled",
]

/// What the journal must give for `all`.
pub const kinds = [
  "usage.settled",
  "usage.released",
  "usage.refused",
  ..step_kinds
]

/// The steps that are new to a reader or changed since, in order and at most
/// `limit`, then the cursor for the next look and whether it has more at once.
pub fn page(
  all: List(Numbered),
  after: Cursor,
  limit: Int,
) -> #(List(Numbered), Cursor, Bool) {
  let #(page, rest) = list.split(news(all, after), limit)
  let position = case after.renewed {
    // The pages before this one were read at this position, not at the last.
    Some(renewed) -> renewed.position
    None -> last_position(all, after.position)
  }
  let next = case rest, list.last(page) {
    [_, ..], Ok(last) if last.number < after.number ->
      Cursor(..after, renewed: Some(Renewed(last.number, position)))
    // What is not in a full page counts as not seen.
    [_, ..], Ok(last) -> Cursor(last.number, position, None)
    _, _ -> Cursor(list.length(all), position, None)
  }
  #(page, next, news(all, next) != [])
}

/// The steps that a reader does not have as they are. In the middle of changes
/// first the rest of them: what changed again waits for the next look.
fn news(all: List(Numbered), after: Cursor) -> List(Numbered) {
  let renewed = case after.renewed {
    Some(renewed) -> renewed.number
    None -> 0
  }
  use one <- list.filter(all)
  one.number > after.number
  || one.number > renewed
  && {
    one.changed.journal > after.position.journal
    || one.changed.history > after.position.history
  }
}

fn last_position(all: List(Numbered), start: Position) -> Position {
  use seen, one <- list.fold(all, start)
  Position(
    int.max(seen.journal, one.changed.journal),
    int.max(seen.history, one.changed.history),
  )
}

/// Every step of a turn. Read the calls and the journal as of one moment, or
/// the numbers are not those of a later look.
pub fn all(
  journal: turn_journals.Journal,
  calls: List(turn_calls.Call),
) -> List(Numbered) {
  let final = journal.final
  let asked =
    list.filter(journal.events, fn(event) { event.kind == "usage.reserved" })
  // A reply belongs to the last attempt of its request.
  let attempts =
    list.fold(asked, dict.new(), fn(found, event) {
      case reply_number(event.request_id) {
        Some(number) -> dict.insert(found, number, event.sequence)
        None -> found
      }
    })
  let money = money(journal.events)
  let #(done, left) =
    list.fold(journal.events, #([], calls), fn(state, event) {
      let #(done, left) = state
      case event.kind, reply_number(event.request_id) {
        "usage.reserved", None -> #(
          [model_call(event, money, final), ..done],
          left,
        )
        "usage.reserved", Some(number) -> {
          // A reply without a request keeps its place by its number.
          let #(before, left) =
            list.split_while(left, fn(call) { call.number < number })
          let #(own, left) = case dict.get(attempts, number) {
            Ok(last) if last == event.sequence ->
              list.split_while(left, fn(call) { call.number == number })
            Ok(_) | Error(Nil) -> #([], left)
          }
          let done = tool_calls(before, final, done)
          let done = [model_call(event, money, final), ..done]
          #(tool_calls(own, final, done), left)
        }
        _, _ -> #(list.append(event_step(event), done), left)
      }
    })
  tool_calls(left, final, done)
  |> list.reverse
  |> list.index_map(fn(step, index) { Numbered(index + 1, step.0, step.1) })
}

/// By request the event that tells its end. An answer counts more than an
/// earlier word that there is none.
fn money(
  events: List(turn_journals.Event),
) -> Dict(String, turn_journals.Event) {
  use found, event <- list.fold(events, dict.new())
  case event.kind, dict.has_key(found, event.request_id) {
    "usage.settled", _ | "usage.released", False | "usage.refused", False ->
      dict.insert(found, event.request_id, event)
    _, _ -> found
  }
}

fn model_call(
  event: turn_journals.Event,
  money: Dict(String, turn_journals.Event),
  final: Option(Int),
) -> #(Position, Step) {
  let asked = or_unknown(event.model, "model")
  let #(changed, outcome) = case dict.get(money, event.request_id), final {
    Ok(end), _ -> #(end.sequence, case end.kind {
      "usage.settled" -> Answered(end.model)
      "usage.refused" -> Refused(asked)
      _ -> NotSent(asked)
    })
    Error(Nil), None -> #(event.sequence, NoAnswerYet(asked))
    Error(Nil), Some(final) -> #(final, AnswerUnknown(asked))
  }
  let spare = option.is_some(model_routes.backup_of(event.request_id))
  #(Position(changed, 0), ModelCall(outcome, spare:))
}

/// The steps of these calls on top of `done`, the last one first.
fn tool_calls(
  calls: List(turn_calls.Call),
  final: Option(Int),
  done: List(#(Position, Step)),
) -> List(#(Position, Step)) {
  use done, call <- list.fold(calls, done)
  let #(ended, outcome) = case call.state, final {
    turn_calls.Returned, _ -> #(0, Returned(call.changed))
    turn_calls.Held, _ -> #(0, Held)
    turn_calls.Started, None -> #(0, StartedNoResult)
    turn_calls.Started, Some(final) -> #(final, OutcomeUnknown)
    turn_calls.Unmarked, None -> #(0, NoResultYet)
    turn_calls.Unmarked, Some(final) -> #(final, NoResult)
  }
  let step = ToolCall(call.reply, call.place, outcome)
  [#(Position(ended, call.changed), step), ..done]
}

fn event_step(event: turn_journals.Event) -> List(#(Position, Step)) {
  let step = fn(step) { [#(Position(event.sequence, 0), step)] }
  let approval = fn(kind) {
    let person = case event.person {
      "" -> None
      person -> Some(person)
    }
    step(Approval(kind, or_unknown(event.subject, "tool"), person))
  }
  case event.kind {
    "tool.read" -> step(DocumentRead(or_unknown(event.subject, "document")))
    "approval.requested" -> approval(Asked)
    "approval.approved" -> approval(Approved)
    "approval.denied" -> approval(Denied)
    "approval.used" -> approval(Used)
    "approval.cancelled" -> approval(Cancelled)
    _ -> []
  }
}

fn or_unknown(text: String, what: String) -> String {
  case text {
    "" -> "unknown " <> what
    _ -> text
  }
}

/// A fact that is an identifier or a code.
pub fn code(event: audit.Event, name: String) -> Option(String) {
  case dict.get(event.facts, name) {
    Ok(audit.Code(value)) -> Some(value)
    Ok(audit.Number(_)) | Error(Nil) -> None
  }
}

/// The request number in `TURN/model-N` or in a later attempt `TURN/model-N/K`.
pub fn reply_number(request_id: String) -> Option(Int) {
  case string.split(request_id, "/") {
    [_, "model-" <> number, ..] -> option.from_result(int.parse(number))
    _ -> None
  }
}

/// A cursor as the API writes it.
pub fn cursor_text(cursor: Cursor) -> String {
  let part = fn(number, position: Position) {
    [number, position.journal, position.history]
  }
  let first = part(cursor.number, cursor.position)
  case cursor.renewed {
    Some(renewed) -> list.append(first, part(renewed.number, renewed.position))
    None -> first
  }
  |> list.map(int.to_string)
  |> string.join(".")
}

pub fn parse_cursor(text: String) -> Option(Cursor) {
  use numbers <- option.then(
    list.try_map(string.split(text, "."), int.parse) |> option.from_result,
  )
  case list.all(numbers, fn(number) { number >= 0 }), numbers {
    True, [number, journal, history] ->
      Some(Cursor(number, Position(journal, history), None))
    True, [number, journal, history, renewed, later_journal, later_history] -> {
      let later = Position(later_journal, later_history)
      let renewed = Some(Renewed(renewed, later))
      Some(Cursor(number, Position(journal, history), renewed))
    }
    _, _ -> None
  }
}
