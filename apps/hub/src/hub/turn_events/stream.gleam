//// The server-sent event stream of one turn. A reader holds only its position:
//// every page comes from the journal, never from memory, so a restart of the
//// hub loses nothing and a slow or gone client holds no database connection.
//// The text of a reply is not in the journal: it is read from the history for
//// the parts that a page names.

import audit
import gleam/bool
import gleam/dict.{type Dict}
import gleam/erlang/process.{type Subject}
import gleam/http/request.{type Request}
import gleam/http/response.{type Response}
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/otp/actor
import gleam/result
import gleam/string
import gleam/string_tree
import gleam/time/calendar
import gleam/time/timestamp
import history
import hub/access
import hub/api_caller.{type Caller}
import hub/context.{type Context}
import hub/key_access
import hub/reply_text
import mist
import wisp

/// How long a reader waits before it asks the journal for new events, and how
/// soon a dropped client is asked to reconnect.
pub const poll_milliseconds = 500

/// How soon a client that lost the stream asks again.
pub const reconnect_milliseconds = 2000

type Message {
  Tick
}

type State {
  State(subject: Subject(Message), after: Int)
}

/// Texts of the parts of a page by their number.
pub type Texts =
  Dict(Int, String)

type Sending {
  Sent
  Gone
}

/// Opens the stream after a position in the journal. Events already stored
/// come out page by page; the final event closes the stream.
pub fn open(
  request: Request(mist.Connection),
  context: Context,
  reader: Caller,
  turn_id: String,
  after: Int,
) -> Response(mist.ResponseData) {
  mist.server_sent_events(
    request,
    response.new(200)
      |> response.set_header("x-accel-buffering", "no")
      // Mist replaces the first of the two with its own `no-cache`.
      |> response.prepend_header("cache-control", "no-store")
      |> response.prepend_header("cache-control", "no-cache"),
    fn(subject) {
      process.send(subject, Tick)
      State(subject, after)
    },
    loop_with(context, reader, turn_id),
  )
}

fn loop_with(
  context: Context,
  reader: Caller,
  turn_id: String,
) -> fn(State, Message, mist.SSEConnection) -> actor.Next(State, Message) {
  fn(state: State, _message: Message, conn: mist.SSEConnection) {
    case next(context, reader, turn_id, state.after) {
      Send(page:, texts:) -> send_page(state, conn, page, texts)
      // Nothing of the page was sent, so the next try starts where this one
      // did.
      Retry -> next_tick(state, state.after, poll_milliseconds)
      Stop -> actor.stop()
    }
  }
}

/// What one tick of a stream does.
pub type Next {
  Send(page: audit.Page, texts: Texts)
  /// Nobody knows now. Nothing goes out.
  Retry
  Stop
}

/// The page after a position, as far as this reader may have it. The session and
/// the right are asked after the reading, so nothing is sent on an older answer.
pub fn next(
  context: Context,
  reader: Caller,
  turn_id: String,
  after: Int,
) -> Next {
  case audit.events_after(context.journal, turn_id:, after:) {
    Ok(page) ->
      case texts(context.history, turn_id, page.events) {
        Ok(texts) -> allowed(context, reader, turn_id, page, texts)
        Error(refusal) ->
          case refusal {
            history.TryAgain -> Retry
            history.InvalidTurnId
            | history.InvalidRequestKey
            | history.InvalidToolCall
            | history.EmptySummary
            | history.InvalidNumber
            | history.EventTooLarge(_)
            | history.EmptyText
            | history.NullCharacter
            | history.RequestKeyReused
            | history.CallsOpen
            | history.UnknownCall
            | history.CallStartedBefore
            | history.CallNotStarted
            | history.UnsafeCut
            | history.UnknownResult
            | history.Failed(_) -> {
              wisp.log_error("turn_events: " <> string.inspect(refusal))
              Stop
            }
          }
      }
    Error(audit.TryAgain) -> Retry
    Error(audit.UnknownTurn) -> {
      wisp.log_error("turn_events: the turn is gone")
      Stop
    }
    Error(audit.UnknownSequence) -> {
      wisp.log_error("turn_events: the journal lost the position")
      Stop
    }
    Error(audit.Failed(detail:)) -> {
      wisp.log_error("audit: " <> detail)
      Stop
    }
  }
}

/// A stream outlives the session and the right that opened it. It ends with the
/// session also while the turn is quiet. A page without events gives nothing
/// away, so it needs no question about the right.
fn allowed(
  context: Context,
  reader: Caller,
  turn_id: String,
  page: audit.Page,
  texts: Texts,
) -> Next {
  case api_caller.still_admitted(context, reader) {
    Ok(True) -> {
      use <- bool.guard(page.events == [], Send(page, texts))
      let may = {
        use reader <- result.try(key_access.reader(context, reader, turn_id))
        case reader {
          None -> Ok(False)
          Some(reader) -> access.may_read_turn(context, reader, turn_id)
        }
      }
      case may {
        Ok(True) -> Send(page, texts)
        Ok(False) -> Stop
        Error(_) -> Retry
      }
    }
    Ok(False) -> Stop
    Error(_) -> Retry
  }
}

fn send_page(
  state: State,
  conn: mist.SSEConnection,
  page: audit.Page,
  texts: Texts,
) -> actor.Next(State, Message) {
  let audit.Page(events:, next:) = page
  case send_all(conn, events, texts) {
    Gone -> actor.stop()
    Sent -> {
      let reached = case list.last(events) {
        Ok(recorded) -> recorded.sequence
        Error(Nil) -> state.after
      }
      case next {
        audit.ReadOn(_) -> next_tick(state, reached, 0)
        audit.Wait(_) -> next_tick(state, reached, poll_milliseconds)
        audit.Ended -> actor.stop()
      }
    }
  }
}

/// One query for all parts of the page. Their numbers grow with the events.
fn texts(
  store: history.HistoryStore,
  turn_id: String,
  events: List(audit.Recorded),
) -> Result(Texts, history.Refusal) {
  let numbers = list.map(events, part_number) |> option.values
  case numbers {
    [] -> Ok(dict.new())
    [first, ..rest] -> {
      let from = list.fold(rest, first, int.min)
      let to = list.fold(rest, first, int.max)
      use parts <- result.map(history.text_parts(store, turn_id:, from:, to:))
      list.map(parts, fn(part) { #(part.number, part.text) })
      |> dict.from_list
    }
  }
}

fn part_number(recorded: audit.Recorded) -> Option(Int) {
  let audit.Event(kind:, facts:, ..) = recorded.event
  use <- bool.guard(kind != reply_text.kind, None)
  case dict.get(facts, reply_text.part_fact) {
    Ok(audit.Number(number)) -> Some(number)
    Ok(audit.Code(_)) | Error(Nil) -> None
  }
}

fn next_tick(
  state: State,
  after: Int,
  delay: Int,
) -> actor.Next(State, Message) {
  let _ = process.send_after(state.subject, delay, Tick)
  actor.continue(State(state.subject, after))
}

fn send_all(
  conn: mist.SSEConnection,
  events: List(audit.Recorded),
  texts: Texts,
) -> Sending {
  case events {
    [] -> Sent
    [recorded, ..rest] ->
      case mist.send_event(conn, frame(recorded, texts)) {
        Ok(_) -> send_all(conn, rest, texts)
        Error(_) -> Gone
      }
  }
}

/// One event as SSE: its number for `Last-Event-ID`, the event as JSON.
pub fn frame(recorded: audit.Recorded, texts: Texts) -> mist.SSEEvent {
  mist.event(string_tree.from_string(payload(recorded, texts)))
  |> mist.event_id(int.to_string(recorded.sequence))
  |> mist.event_retry(reconnect_milliseconds)
}

/// The data of one event: the number, its kind, its facts and the time. A part
/// of a reply also has its `text`, null when the text was deleted.
pub fn payload(recorded: audit.Recorded, texts: Texts) -> String {
  let audit.Recorded(
    sequence:,
    event: audit.Event(turn_id:, kind:, facts:),
    created_at:,
  ) = recorded
  let text = case kind == reply_text.kind {
    False -> []
    True -> {
      let text = {
        use number <- option.then(part_number(recorded))
        dict.get(texts, number) |> option.from_result
      }
      [#("text", json.nullable(text, json.string))]
    }
  }
  json.object([
    #("sequence", json.int(sequence)),
    #("turn_id", json.string(turn_id)),
    #("kind", json.string(kind)),
    #("facts", facts_json(facts)),
    #(
      "created_at",
      json.string(timestamp.to_rfc3339(created_at, calendar.utc_offset)),
    ),
    ..text
  ])
  |> json.to_string
}

fn facts_json(facts: Dict(String, audit.Fact)) -> json.Json {
  facts
  |> dict.to_list
  |> list.sort(fn(left, right) { string.compare(left.0, right.0) })
  |> list.map(fn(pair) { #(pair.0, fact_json(pair.1)) })
  |> json.object
}

fn fact_json(fact: audit.Fact) -> json.Json {
  case fact {
    audit.Number(value) -> json.int(value)
    audit.Code(value) -> json.string(value)
  }
}
