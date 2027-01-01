//// What the next turn of a conversation is told about one that ended without
//// an answer: how it ended and what it had started. The hub writes this from
//// the journal, so no model can leave it out. Only the calls are told: what
//// the model wrote was never checked, and results may hold text from outside.
//// The agent can look again.

import gleam/int
import gleam/list
import gleam/result
import gleam/string
import history

const calls_shown = 30

const argument_bytes = 200

const oversize_bytes = 2000

/// Codes of turns whose own words may be what no model can take.
const oversize = ["context_too_large", "image_too_large", "request_too_large"]

/// How the results of calls that did not run begin, as the loop writes them.
const not_run = ["Not run:", "Skipped:", "не выполнено:", "прервано"]

type Status {
  Open
  Held
  Answered
  NotRun
}

/// The exchanges with the note of each unfinished one in place of its answer.
/// `unfinished` holds the sequence of an exchange, its turn and the code of its
/// failure, "" when the person stopped it.
pub fn told(
  store: history.HistoryStore,
  unfinished: List(#(Int, String, String)),
  exchanges: List(#(Int, List(String), String)),
) -> Result(List(#(Int, List(String), String)), history.Refusal) {
  list.try_map(exchanges, fn(exchange) {
    let #(sequence, asked, _) = exchange
    case list.find(unfinished, fn(one) { one.0 == sequence }) {
      Error(Nil) -> Ok(exchange)
      Ok(#(_, turn_id, code)) -> {
        use recorded <- result.map(history.read_history(store, turn_id:))
        let asked = case list.contains(oversize, code) {
          True -> list.map(asked, cut(_, oversize_bytes))
          False -> asked
        }
        #(
          sequence,
          asked,
          note(code, list.map(recorded, fn(one) { one.event })),
        )
      }
    }
  })
}

fn note(code: String, events: List(history.Event)) -> String {
  let ending = case code {
    "" -> "the person stopped it. Take it up again only if they ask."
    _ -> "it failed (" <> code <> "). What it was asked is not done."
  }
  let made = list.fold(events, [], add)
  "[The turn for the message above ended without an answer: "
  <> ending
  <> "]"
  <> calls(list.reverse(made))
}

/// `made` holds the newest call first.
fn add(
  made: List(#(history.ToolCall, Status)),
  event: history.Event,
) -> List(#(history.ToolCall, Status)) {
  case event {
    history.Said(history.ModelReply(tool_calls:, ..)) ->
      list.fold(tool_calls, made, fn(made, call) { [#(call, Open), ..made] })
    history.Said(history.ToolResult(call_id:, content:, ..)) -> {
      let status = case list.any(not_run, string.starts_with(content, _)) {
        True -> NotRun
        False -> Answered
      }
      mark(made, call_id, status)
    }
    history.CallStarted(call_id:) -> mark(made, call_id, Open)
    history.CallHeld(call_id:) -> mark(made, call_id, Held)
    history.Said(history.System(_))
    | history.Said(history.User(_))
    | history.Compacted(_) -> made
  }
}

/// Some models number the calls of each reply anew: the newest one is meant.
fn mark(
  calls: List(#(history.ToolCall, Status)),
  id: String,
  status: Status,
) -> List(#(history.ToolCall, Status)) {
  case calls {
    [] -> []
    [#(call, _), ..rest] if call.id == id -> [#(call, status), ..rest]
    [first, ..rest] -> [first, ..mark(rest, id, status)]
  }
}

fn calls(made: List(#(history.ToolCall, Status))) -> String {
  let omitted = int.max(list.length(made) - calls_shown, 0)
  let lines =
    list.drop(made, omitted)
    |> list.map(fn(one) {
      let #(call, status) = one
      let arguments = string.replace(call.arguments, "\n", " ")
      "- "
      <> call.name
      <> " "
      <> cut(arguments, argument_bytes)
      <> ": "
      <> case status {
        Open -> "no result, it may or may not have run"
        Held -> "did not run, it waited for a person"
        Answered -> "returned"
        NotRun -> "did not run"
      }
    })
  case lines, omitted {
    [], _ -> ""
    _, 0 -> "\n\n" <> heading <> string.join(lines, "\n")
    _, _ ->
      "\n\n"
      <> heading
      <> "("
      <> int.to_string(omitted)
      <> " earlier calls are not listed)\n"
      <> string.join(lines, "\n")
  }
}

const heading =
  "Calls it made, oldest first. Check their effects before you repeat one.\n"

fn cut(text: String, bytes: Int) -> String {
  let head = history.prefix(text, bytes)
  case head == text {
    True -> text
    False -> head <> " [...]"
  }
}
