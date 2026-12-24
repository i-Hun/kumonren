//// The server-sent event stream of one turn. A reader holds only its position:
//// every page comes from the journal, never from memory, so a restart of the
//// hub loses nothing and a slow or gone client holds no database connection.
//// The text of a reply is not in the journal: it is read from the history for
//// the parts that a page names.
////
//// A stream that has every stored event asks nothing more: the watcher of this
//// hub asks for all of them and wakes it. If the watcher is silent, the stream
//// reads by itself.

import audit
import gleam/bool
import gleam/dict.{type Dict}
import gleam/erlang/atom
import gleam/erlang/process.{type Subject}
import gleam/http/request.{type Request}
import gleam/http/response.{type Response}
import gleam/int
import gleam/json
import gleam/list
import gleam/option
import gleam/otp/actor
import gleam/result
import gleam/string
import gleam/string_tree
import gleam/time/calendar
import gleam/time/timestamp
import glisten/socket/options
import glisten/transport
import history
import hub/access
import hub/context.{type Context}
import hub/reply_text
import hub/turn_events/watcher
import mist
import people.{type Person}
import wisp

/// How soon a dropped client is asked to reconnect.
pub const reconnect_milliseconds = 2000

/// How often a waiting stream looks whether its watcher and its client are
/// still there. This costs no database.
const check_milliseconds = 2000

type Message {
  Open
  Read
  Check
  Heard(watcher.Signal)
  /// The client sent something, which has no meaning here.
  Received
  ClientLeft
}

type State {
  State(
    subject: Subject(Message),
    after: Int,
    /// Whether the watcher has confirmed the last registration.
    watched: Bool,
  )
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
  reader: Person,
  turn_id: String,
  after: Int,
) -> Response(mist.ResponseData) {
  mist.server_sent_events(
    request,
    response.new(200) |> response.set_header("x-accel-buffering", "no"),
    fn(subject) {
      process.send(subject, Open)
      State(subject:, after:, watched: False)
    },
    loop_with(context, reader, turn_id, client_is_there(request)),
  )
}

/// Mist hands the socket over silent: a client that leaves shows only in a
/// failed write, and a turn that waits writes nothing. So the socket is asked to
/// tell. An answer other than yes means that it is closed already.
///
/// Not before the first check: Mist gives the socket to the stream only after
/// the start of the stream, and fails if it closes in that moment.
fn client_is_there(request: Request(mist.Connection)) -> fn() -> Bool {
  let connection = request.body
  fn() {
    transport.set_opts(connection.transport, connection.socket, [
      options.ActiveMode(options.Once),
    ])
    == Ok(Nil)
  }
}

/// What the stream listens to: its own messages and those of the socket.
fn listening(subject: Subject(Message)) -> process.Selector(Message) {
  process.new_selector()
  |> process.select(subject)
  |> process.select_record(atom.create("tcp"), 2, fn(_) { Received })
  |> process.select_record(atom.create("tcp_closed"), 1, fn(_) { ClientLeft })
  |> process.select_record(atom.create("tcp_error"), 2, fn(_) { ClientLeft })
}

fn loop_with(
  context: Context,
  reader: Person,
  turn_id: String,
  client_is_there: fn() -> Bool,
) -> fn(State, Message, mist.SSEConnection) -> actor.Next(State, Message) {
  fn(state: State, message: Message, conn: mist.SSEConnection) {
    let read = fn() {
      case next(context, reader, turn_id, state.after) {
        Send(page:, texts:) ->
          send_page(context, turn_id, state, conn, page, texts)
        // Nothing of the page was sent. The watcher compares positions, so its
        // next question wakes this stream again.
        Retry -> wait(context, turn_id, state)
        Stop -> actor.stop()
      }
    }
    case message {
      Open -> {
        process.send(state.subject, Read)
        process.send_after(state.subject, check_milliseconds, Check)
        actor.continue(state)
        |> actor.with_selector(listening(state.subject))
      }
      Read | Heard(watcher.News) -> read()
      Heard(watcher.Watched) -> actor.continue(State(..state, watched: True))
      Check -> {
        use <- bool.lazy_guard(!client_is_there(), actor.stop)
        process.send_after(state.subject, check_milliseconds, Check)
        case state.watched {
          // Perhaps with a new watcher, which knows nobody.
          True -> wait(context, turn_id, state)
          False -> read()
        }
      }
      Received -> actor.continue(state)
      ClientLeft -> actor.stop()
    }
  }
}

/// Registers the position. Until the watcher confirms, the stream counts as not
/// watched, and the next check reads.
fn wait(
  context: Context,
  turn_id: String,
  state: State,
) -> actor.Next(State, Message) {
  watcher.watch(
    context.watcher,
    watcher.Reader(
      stream: process.self(),
      turn_id:,
      after: state.after,
      hear: fn(signal) { process.send(state.subject, Heard(signal)) },
    ),
  )
  actor.continue(State(..state, watched: False))
}

/// What one reading of a stream gives.
pub type Next {
  Send(page: audit.Page, texts: Texts)
  /// Nobody knows now. Nothing goes out.
  Retry
  Stop
}

/// The page after a position, as far as this reader may have it. The right is
/// asked after the reading, so nothing is sent on an older answer.
pub fn next(
  context: Context,
  reader: Person,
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

/// A stream outlives the right that opened it. A page without events gives
/// nothing away and needs no question.
fn allowed(
  context: Context,
  reader: Person,
  turn_id: String,
  page: audit.Page,
  texts: Texts,
) -> Next {
  use <- bool.guard(page.events == [], Send(page, texts))
  case access.may_read_turn(context, reader, turn_id) {
    Ok(True) -> Send(page, texts)
    Ok(False) -> Stop
    Error(Nil) -> Retry
  }
}

fn send_page(
  context: Context,
  turn_id: String,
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
        audit.ReadOn(_) -> {
          process.send(state.subject, Read)
          actor.continue(State(..state, after: reached))
        }
        audit.Wait(_) -> wait(context, turn_id, State(..state, after: reached))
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
  let numbers = list.filter_map(events, part_number)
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

fn part_number(recorded: audit.Recorded) -> Result(Int, Nil) {
  let audit.Event(kind:, facts:, ..) = recorded.event
  use <- bool.guard(kind != reply_text.kind, Error(Nil))
  case dict.get(facts, reply_text.part_fact) {
    Ok(audit.Number(number)) -> Ok(number)
    Ok(audit.Code(_)) | Error(Nil) -> Error(Nil)
  }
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
      let text = part_number(recorded) |> result.try(dict.get(texts, _))
      [#("text", json.nullable(option.from_result(text), json.string))]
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
