//// What the next turn of a conversation is told about one that ended without
//// an answer: how it ended and what it had started. The hub writes this from
//// the journal, so no model can leave it out. Only the calls are told, each
//// with a short start of its arguments: what else the model wrote was never
//// checked, and results may hold text from outside. The agent can look again.

import gleam/bit_array
import gleam/int
import gleam/list
import gleam/result
import gleam/string
import history

const calls_shown = 30

/// Older turns of this kind keep their words and lose the list of their calls:
/// their journals are read for every model request.
const turns_listed = 3

const name_bytes = 100

const argument_bytes = 200

const oversize_bytes = 2000

/// The least that the words of a turn keep in a small window.
const words_floor = 200

/// Codes of turns whose own words may be what no model can take.
const oversize = ["context_too_large", "image_too_large", "request_too_large"]

/// What the loop and the hub write for a call that was marked as started and
/// still did nothing.
const denied = "not sent: the person denied this call"

const unanswered = "not sent: the deadline of the question passed"

/// What they write when nobody knows whether it did. The loop owns the words.
const unknown = [
  "прервано",
  "инструмент упал в своём процессе",
  "исход неизвестен: движок прервался во время вызова, повторно не выполнялся",
  "нет отчёта: инструмент не сообщил результат",
]

type Status {
  /// The journal has no mark that it started, and no result.
  Unstarted
  Started
  Held
  /// A result, and no mark that it started: it did not run.
  Refused
  Answered
  Denied
  Unanswered
  Unknown
  /// Another result that says "not sent: ", after a start mark.
  NotSent
}

/// The exchanges with the note of each unfinished one in place of its answer.
/// `unfinished` holds the sequence of an exchange, its turn and the code of its
/// failure, "" when it was stopped. The words and the note are kept to a share
/// of `window`, the input limit of the model, so that the conversation can go on.
pub fn told(
  store: history.HistoryStore,
  unfinished: List(#(Int, String, String)),
  exchanges: List(#(Int, List(String), String)),
  window: Int,
) -> Result(List(#(Int, List(String), String)), history.Refusal) {
  let listed =
    list.reverse(unfinished)
    |> list.take(turns_listed)
    |> list.map(fn(one) { one.0 })
  list.try_map(exchanges, fn(exchange) {
    let #(sequence, asked, _) = exchange
    case list.find(unfinished, fn(one) { one.0 == sequence }) {
      Error(Nil) -> Ok(exchange)
      Ok(#(_, turn_id, code)) -> {
        use recorded <- result.map(case list.contains(listed, sequence) {
          True -> history.read_history(store, turn_id:)
          False -> Ok([])
        })
        let events = list.map(recorded, fn(one) { one.event })
        #(sequence, words(asked, code, window), note(code, events, window / 8))
      }
    }
  })
}

fn words(asked: List(String), code: String, window: Int) -> List(String) {
  let share = int.max(window / 4 / int.max(list.length(asked), 1), words_floor)
  let bytes = case list.contains(oversize, code) {
    True -> int.min(share, oversize_bytes)
    False -> share
  }
  list.map(asked, cut(_, bytes))
}

fn note(code: String, events: List(history.Event), bytes: Int) -> String {
  let ending = case code {
    "" -> "it was stopped. Go on with it only if you are asked to."
    _ -> "it failed (" <> code <> "). What it was asked is not done."
  }
  let made = list.fold(events, [], add)
  "[The turn for the message above ended without an answer: "
  <> ending
  <> "]"
  <> calls(made, bytes)
}

/// `made` holds the newest call first.
fn add(
  made: List(#(history.ToolCall, Status)),
  event: history.Event,
) -> List(#(history.ToolCall, Status)) {
  case event {
    history.Said(history.ModelReply(tool_calls:, ..)) ->
      list.fold(tool_calls, made, fn(made, call) {
        [#(call, Unstarted), ..made]
      })
    history.Said(history.ToolResult(call_id:, content:, ..)) ->
      mark(made, call_id, fn(status) { answered(status, content) })
    history.CallStarted(call_id:) -> mark(made, call_id, fn(_) { Started })
    history.CallHeld(call_id:) -> mark(made, call_id, fn(_) { Held })
    history.Said(history.System(_))
    | history.Said(history.User(_))
    | history.Compacted(_) -> made
  }
}

/// The mark tells whether a call ran, not the text of its result, which a tool
/// chooses. The few texts of our own are compared as a whole; any other that
/// says "not sent: " is told as its answer, which does not prove it did not run.
fn answered(before: Status, content: String) -> Status {
  case before {
    Unstarted | Refused -> Refused
    Started | Held | Answered | Denied | Unanswered | Unknown | NotSent ->
      case content {
        _ if content == denied -> Denied
        _ if content == unanswered -> Unanswered
        _ ->
          case list.contains(unknown, content) {
            True -> Unknown
            False ->
              case string.starts_with(content, "not sent: ") {
                True -> NotSent
                False -> Answered
              }
          }
      }
  }
}

/// Some models number the calls of each reply anew: the newest one is meant.
fn mark(
  made: List(#(history.ToolCall, Status)),
  id: String,
  change: fn(Status) -> Status,
) -> List(#(history.ToolCall, Status)) {
  case made {
    [] -> []
    [#(call, status), ..rest] if call.id == id -> [
      #(call, change(status)),
      ..rest
    ]
    [first, ..rest] -> [first, ..mark(rest, id, change)]
  }
}

/// The newest calls that fit into `bytes`, oldest first.
fn calls(made: List(#(history.ToolCall, Status)), bytes: Int) -> String {
  let #(lines, _) =
    list.take(made, calls_shown)
    |> list.fold_until(#([], 0), fn(found, one) {
      let line = line(one.0, one.1)
      let used = found.1 + bit_array.byte_size(bit_array.from_string(line))
      case used > bytes && found.0 != [] {
        True -> list.Stop(found)
        False -> list.Continue(#([line, ..found.0], used))
      }
    })
  let omitted = case list.length(made) - list.length(lines) {
    0 -> ""
    more -> "(" <> int.to_string(more) <> " earlier calls are not listed)\n"
  }
  case lines {
    [] -> ""
    _ ->
      "\n\nCalls it made, oldest first. Check their effects before you repeat "
      <> "one.\n"
      <> omitted
      <> string.join(lines, "\n")
  }
}

fn line(call: history.ToolCall, status: Status) -> String {
  "- "
  <> cut(flat(call.name), name_bytes)
  <> " "
  <> cut(flat(call.arguments), argument_bytes)
  <> ": "
  <> case status {
    Unstarted | Refused -> "did not run"
    Held -> "did not run, it waited for a person"
    Denied -> "did not run, the person denied it"
    Unanswered -> "did not run, nobody answered in time"
    Started | Unknown -> "no result, it may or may not have run"
    Answered -> "returned"
    NotSent -> "it answered that it was not sent"
  }
}

fn flat(text: String) -> String {
  string.replace(text, "\r", " ") |> string.replace("\n", " ")
}

fn cut(text: String, bytes: Int) -> String {
  let head = history.prefix(text, bytes)
  case head == text {
    True -> text
    False -> head <> " [...]"
  }
}
