//// Journal facts for a turn handoff. Model text and retellings are not receipts.

import gleam/bit_array
import gleam/dict.{type Dict}
import gleam/dynamic/decode
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import history.{
  CallHeld, CallStarted, Compacted, ModelReply, Said, System, ToolResult, User,
}
import hub/call_outcome.{
  type Outcome, Aborted, NotRun, Returned, Unknown, Waiting,
}

type Dispatch {
  Requested
  Started
  Held
}

type Pending {
  Pending(call: history.ToolCall, dispatch: Dispatch)
}

type Batch {
  Batch(replay: Option(String), reports: Dict(String, Outcome))
}

type Changes {
  Changes(total: Int, write: Option(Int), edit: Option(Int))
}

type Evidence {
  Evidence(
    pending: Dict(String, Pending),
    batch: Batch,
    counts: Dict(Outcome, Int),
    changes: Changes,
    recent: List(#(String, String)),
    /// The calls of the latest model reply, in its order.
    asked: List(history.ToolCall),
    settled: Dict(String, #(Outcome, String)),
    /// Of the earlier replies, newest first.
    actions: List(Action),
  )
}

/// One call of a turn. A call without a result has no output.
pub type Action {
  Action(
    tool: String,
    arguments: String,
    outcome: String,
    output: Option(String),
  )
}

pub type Review {
  Review(text: String, uncertain: Bool, recent: List(#(String, String)))
}

pub fn render(
  events: List(#(history.Recorded, Option(String))),
  through: Int,
) -> String {
  review(events, through).text
}

/// The optional replay input belongs to the same batch as the result.
pub fn review(
  events: List(#(history.Recorded, Option(String))),
  through: Int,
) -> Review {
  let seen =
    list.fold_until(events, initial(), fn(seen, row) {
      let #(record, replay) = row
      case record.sequence > through {
        True -> list.Stop(seen)
        False -> list.Continue(observe(seen, record, replay))
      }
    })
  let seen =
    dict.fold(seen.pending, seen, fn(seen, _, pending) {
      case pending.dispatch {
        Started -> count(seen, Unknown)
        Held -> count(seen, Waiting)
        Requested -> seen
      }
    })
  let outcomes =
    [Returned, call_outcome.Failed, Unknown, Aborted, Waiting, NotRun]
    |> list.filter_map(fn(outcome) {
      case dict.get(seen.counts, outcome) {
        Error(Nil) -> Error(Nil)
        Ok(total) ->
          Ok(int.to_string(total) <> " " <> call_outcome.label(outcome))
      }
    })
    |> string.join(", ")
  let text = case outcomes {
    "" -> ""
    _ -> describe_changes("Tool outcomes: " <> outcomes <> ".", seen.changes)
  }
  // Killing an in-flight tool does not undo an effect already dispatched.
  let uncertain =
    dict.has_key(seen.counts, Unknown) || dict.has_key(seen.counts, Aborted)
  Review(text, uncertain, seen.recent)
}

/// Every call of the turn in order, with the same outcome that a review counts.
pub fn actions(
  events: List(#(history.Recorded, Option(String))),
) -> List(Action) {
  let seen =
    list.fold(events, initial(), fn(seen, row) { observe(seen, row.0, row.1) })
  list.reverse(flush(seen).actions)
}

fn initial() -> Evidence {
  Evidence(
    pending: dict.new(),
    batch: Batch(None, dict.new()),
    counts: dict.new(),
    changes: Changes(0, None, None),
    recent: [],
    asked: [],
    settled: dict.new(),
    actions: [],
  )
}

fn flush(seen: Evidence) -> Evidence {
  let actions =
    list.fold(seen.asked, seen.actions, fn(actions, call) {
      let #(outcome, output) = case dict.get(seen.settled, call.id) {
        Ok(#(outcome, output)) -> #(outcome, Some(output))
        Error(Nil) ->
          case dict.get(seen.pending, call.id) {
            Ok(Pending(_, Started)) -> #(Unknown, None)
            Ok(Pending(_, Held)) -> #(Waiting, None)
            Ok(Pending(_, Requested)) | Error(Nil) -> #(NotRun, None)
          }
      }
      let outcome = call_outcome.label(outcome)
      [Action(call.name, call.arguments, outcome, output), ..actions]
    })
  Evidence(..seen, asked: [], settled: dict.new(), actions:)
}

fn settle(
  seen: Evidence,
  id: String,
  outcome: Outcome,
  output: String,
) -> Evidence {
  let settled = dict.insert(seen.settled, id, #(outcome, output))
  count(Evidence(..seen, settled:), outcome)
}

/// Result numbers are stable references into the journal, not model-supplied
/// call IDs or paths. Only fixed ASCII and decimal numbers survive escaping.
fn describe_changes(outcomes: String, changes: Changes) -> String {
  case changes.total {
    0 -> outcomes
    total -> {
      let facts =
        outcomes <> " Journal confirmed file changes: " <> int.to_string(total)
      let latest =
        [#("write", changes.write), #("edit", changes.edit)]
        |> list.filter_map(fn(item) {
          case item.1 {
            None -> Error(Nil)
            Some(number) -> Ok(item.0 <> " #" <> int.to_string(number))
          }
        })
        |> string.join(", ")
      let text = facts <> " (latest results: " <> latest <> ")."
      case string.code_unit_size(text) <= 320 {
        True -> text
        False -> facts <> "."
      }
    }
  }
}

fn count(seen: Evidence, outcome: Outcome) -> Evidence {
  let counts =
    dict.upsert(seen.counts, outcome, fn(total) {
      case total {
        None -> 1
        Some(total) -> total + 1
      }
    })
  Evidence(..seen, counts:)
}

fn observe(
  seen: Evidence,
  record: history.Recorded,
  replay: Option(String),
) -> Evidence {
  case record.event {
    Said(ModelReply(tool_calls: calls, ..)) -> {
      let pending =
        list.fold(calls, dict.new(), fn(pending, call) {
          dict.insert(pending, call.id, Pending(call, Requested))
        })
      Evidence(..flush(seen), pending:, asked: calls)
    }
    CallStarted(id) -> mark(seen, id, Started)
    CallHeld(id) -> mark(seen, id, Held)
    Said(ToolResult(id, content, image)) -> {
      let pending = dict.delete(seen.pending, id)
      let next = Evidence(..seen, pending:)
      case dict.get(seen.pending, id) {
        Ok(Pending(call, Started)) -> {
          let batch = case seen.batch.replay == replay {
            True -> seen.batch
            False -> Batch(replay, call_outcome.reports(replay))
          }
          let outcome = call_outcome.reported(batch.reports, call, content)
          let label = call_outcome.label(outcome)
          let recent = [#(call.name, label), ..next.recent]
          let next =
            settle(Evidence(..next, batch:, recent:), id, outcome, content)
          case outcome == Returned && image == None {
            False -> next
            True -> confirm(next, call, content, record.sequence)
          }
        }
        Ok(Pending(_, Requested)) -> settle(next, id, NotRun, content)
        Ok(Pending(_, Held)) -> settle(next, id, Waiting, content)
        Error(Nil) -> next
      }
    }
    Said(System(_)) | Said(User(_)) | Compacted(_) -> seen
  }
}

fn mark(seen: Evidence, id: String, dispatch: Dispatch) -> Evidence {
  case dict.get(seen.pending, id) {
    Ok(Pending(call, _)) ->
      Evidence(
        ..seen,
        pending: dict.insert(seen.pending, id, Pending(call, dispatch)),
      )
    Error(Nil) -> seen
  }
}

fn confirm(
  seen: Evidence,
  call: history.ToolCall,
  receipt: String,
  number: Int,
) -> Evidence {
  let changes = seen.changes
  let total = changes.total + 1
  case call.name {
    "write" ->
      case written(call.arguments, receipt) {
        True ->
          Evidence(
            ..seen,
            changes: Changes(..changes, total:, write: Some(number)),
          )
        False -> seen
      }
    "edit" ->
      case edited(call.arguments, receipt) {
        True ->
          Evidence(
            ..seen,
            changes: Changes(..changes, total:, edit: Some(number)),
          )
        False -> seen
      }
    _ -> seen
  }
}

fn written(arguments: String, receipt: String) -> Bool {
  let decoder = {
    use path <- decode.field("path", decode.string)
    use content <- decode.field("content", decode.string)
    decode.success(#(path, content))
  }
  case json.parse(arguments, decoder) {
    Ok(#(path, content)) ->
      valid_path(path)
      && !string.contains(content, "\u{0000}")
      && receipt
      == "wrote "
      <> int.to_string(string.code_unit_size(content))
      <> " bytes to "
      <> path
      && exact_fields(arguments, 2)
    Error(_) -> False
  }
}

fn edited(arguments: String, receipt: String) -> Bool {
  let decoder = {
    use path <- decode.field("path", decode.string)
    use old <- decode.field("old_text", decode.string)
    use new <- decode.field("new_text", decode.string)
    decode.success(#(path, old, new))
  }
  case json.parse(arguments, decoder) {
    Ok(#(path, old, new)) ->
      valid_path(path)
      && old != ""
      && old != new
      && !string.contains(old, "\u{0000}")
      && !string.contains(new, "\u{0000}")
      && matches_line(path, receipt)
      && exact_fields(arguments, 3)
    Error(_) -> False
  }
}

fn valid_path(path: String) -> Bool {
  path != "" && !string.contains(path, "\u{0000}")
}

fn matches_line(path: String, receipt: String) -> Bool {
  case string.split_once(receipt, "edited " <> path <> " at line ") {
    Ok(#("", line)) ->
      string.code_unit_size(line) <= 19
      && case int.parse(line) {
        Ok(number) -> number > 0 && int.to_string(number) == line
        Error(Nil) -> False
      }
    Ok(_) | Error(Nil) -> False
  }
}

/// JSON decoders merge duplicate keys. After decoding the required string
/// fields, four unescaped quotes per field rules out extra or repeated keys.
fn exact_fields(arguments: String, fields: Int) -> Bool {
  count_quotes(bit_array.from_string(arguments), 4 * fields)
}

fn count_quotes(bytes: BitArray, remaining: Int) -> Bool {
  case bytes {
    <<"\\", _, rest:bytes>> -> count_quotes(rest, remaining)
    <<"\"", rest:bytes>> -> count_quotes(rest, remaining - 1)
    <<_, rest:bytes>> -> count_quotes(rest, remaining)
    _ -> remaining == 0
  }
}
