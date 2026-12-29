//// The server-sent event stream of one turn. A reader holds only its position:
//// every page comes from the journal, never from memory, so a restart of the
//// hub loses nothing and a slow or gone client holds no database connection.
//// The text of a reply is not in the journal: it is read from the history for
//// the parts that a page names.
////
//// A stream that has every stored event asks nothing more: the watcher of this
//// hub asks for all of them and wakes it. If the watcher is silent, the stream
//// reads by itself.
////
//// More than a thousand streams may wait at once, so one that waits keeps only
//// what it needs to go on.

import audit
import ffi
import gleam/bool
import gleam/dict
import gleam/erlang/atom
import gleam/erlang/process.{type Subject}
import gleam/http/request.{type Request}
import gleam/http/response.{type Response}
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/otp/actor
import gleam/result
import gleam/string
import glisten/socket/options
import glisten/transport
import history
import hub/access
import hub/api_caller.{type Caller}
import hub/context.{type Context}
import hub/key_access
import hub/turn_events/frame
import hub/turn_events/watcher
import mist
import wisp

/// How often a waiting stream looks whether its watcher and its client are
/// still there. This costs no database.
const check_milliseconds = 2000

/// How often a waiting stream asks whether the session of its reader still
/// holds. Every page asks again before it goes out, so this only ends streams
/// that have nothing to say.
const session_milliseconds = 10_000

type Message {
  Open
  Read
  Check
  CheckSession
  Heard(watcher.Signal)
  /// The client sent something, which has no meaning here.
  Received
  ClientLeft
}

type State {
  State(
    subject: Subject(Message),
    after: Int,
    /// Kept across heartbeats so a new watcher sees the same registration.
    read_ms: Int,
    /// Whether the watcher has confirmed the last registration.
    watched: Bool,
  )
}

type Sending {
  Sent
  Gone
}

/// Opens the stream after a position in the journal. `session_id` is the session
/// of the turn. Events already stored come out page by page; the final event
/// closes the stream.
pub fn open(
  request: Request(mist.Connection),
  context: Context,
  reader: Caller,
  session_id: String,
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
      process.send(subject, Open)
      State(subject:, after:, read_ms: ffi.monotonic_ms(), watched: False)
    },
    loop_with(
      context,
      reader,
      session_id,
      turn_id,
      client_is_there(request.body),
    ),
  )
}

/// Mist hands the socket over silent: a client that leaves shows only in a
/// failed write, and a turn that waits writes nothing. So the socket is asked to
/// tell. An answer other than yes means that it is closed already.
///
/// Not before the first check: Mist gives the socket to the stream only after
/// the start of the stream, and fails if it closes in that moment.
fn client_is_there(connection: mist.Connection) -> fn() -> Bool {
  fn() {
    transport.set_opts(connection.transport, connection.socket, [
      options.ActiveMode(options.Once),
    ])
    == Ok(Nil)
  }
}

/// What the stream listens to: its own messages and those of the socket. TLS ends
/// in front of the hub, so the socket is plain TCP and `ssl_closed` cannot come.
fn listening(subject: Subject(Message)) -> process.Selector(Message) {
  process.new_selector()
  |> process.select(subject)
  |> process.select_record(atom.create("tcp"), 2, fn(_) { Received })
  |> process.select_record(atom.create("tcp_closed"), 1, fn(_) { ClientLeft })
  |> process.select_record(atom.create("tcp_error"), 2, fn(_) { ClientLeft })
}

fn loop_with(
  context: Context,
  reader: Caller,
  session_id: String,
  turn_id: String,
  client_is_there: fn() -> Bool,
) -> fn(State, Message, mist.SSEConnection) -> actor.Next(State, Message) {
  fn(state: State, message: Message, conn: mist.SSEConnection) {
    let read = fn() {
      let state = State(..state, read_ms: ffi.monotonic_ms())
      case next(context, reader, session_id, turn_id, state.after) {
        Send(page:, texts:) ->
          send_page(context, turn_id, state, conn, page, texts)
        // Nothing of the page was sent. The watcher compares positions, so its
        // next question wakes this stream again.
        Retry -> rest(context, turn_id, state)
        Stop -> actor.stop()
      }
    }
    case message {
      Open -> {
        process.send(state.subject, Read)
        process.send_after(state.subject, check_milliseconds, Check)
        process.send_after(state.subject, session_milliseconds, CheckSession)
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
      CheckSession ->
        case api_caller.still_admitted(context, reader) {
          Ok(False) -> actor.stop()
          Ok(True) | Error(_) -> {
            process.send_after(
              state.subject,
              session_milliseconds,
              CheckSession,
            )
            actor.continue(state)
          }
        }
      Received -> actor.continue(state)
      ClientLeft -> actor.stop()
    }
  }
}

/// Waits after a reading. The page and its texts are garbage now, and a process
/// that waits would keep them.
fn rest(
  context: Context,
  turn_id: String,
  state: State,
) -> actor.Next(State, Message) {
  ffi.collect_garbage()
  wait(context, turn_id, state)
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
      read_ms: state.read_ms,
      hear: fn(signal) { process.send(state.subject, Heard(signal)) },
    ),
  )
  actor.continue(State(..state, watched: False))
}

/// What one reading of a stream gives.
pub type Next {
  Send(page: audit.Page, texts: frame.Texts)
  /// Nobody knows now. Nothing goes out.
  Retry
  Stop
}

/// The page after a position, as far as this reader may have it. The session and
/// the right are asked after the reading, so nothing is sent on an older answer.
pub fn next(
  context: Context,
  reader: Caller,
  session_id: String,
  turn_id: String,
  after: Int,
) -> Next {
  case audit.events_after(context.journal, turn_id:, after:) {
    Ok(page) ->
      case texts(context.history, turn_id, page.events) {
        Ok(texts) -> allowed(context, reader, session_id, page, texts)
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
  session_id: String,
  page: audit.Page,
  texts: frame.Texts,
) -> Next {
  case api_caller.still_admitted(context, reader) {
    Ok(True) -> {
      use <- bool.guard(page.events == [], Send(page, texts))
      let may = {
        let who = key_access.reader(context, reader, Some(session_id))
        use person <- result.try(who)
        case person {
          None -> Ok(False)
          Some(person) -> access.may_read_session(context, person, session_id)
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
  context: Context,
  turn_id: String,
  state: State,
  conn: mist.SSEConnection,
  page: audit.Page,
  texts: frame.Texts,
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
        audit.Wait(_) -> rest(context, turn_id, State(..state, after: reached))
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
) -> Result(frame.Texts, history.Refusal) {
  let range =
    list.fold(events, None, fn(range, event) {
      case frame.part_number(event), range {
        None, _ -> range
        Some(number), None -> Some(#(number, number))
        Some(number), Some(#(low, high)) ->
          Some(#(int.min(number, low), int.max(number, high)))
      }
    })
  case range {
    None -> Ok(dict.new())
    Some(#(from, to)) -> {
      use parts <- result.map(history.text_parts(store, turn_id:, from:, to:))
      list.map(parts, fn(part) { #(part.number, part.text) })
      |> dict.from_list
    }
  }
}

fn send_all(
  conn: mist.SSEConnection,
  events: List(audit.Recorded),
  texts: frame.Texts,
) -> Sending {
  case events {
    [] -> Sent
    [recorded, ..rest] ->
      case mist.send_event(conn, frame.event(recorded, texts)) {
        Ok(_) -> send_all(conn, rest, texts)
        Error(_) -> Gone
      }
  }
}
