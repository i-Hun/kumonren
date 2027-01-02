//// What the turns of an attempt did, from the records of the hub: every call
//// with its outcome, arguments and a short cut of its output, as data for the
//// judge. Left out are the answers of a person to `ask`, the output of
//// `session_search` and the quote of `conversation_mode`. Other arguments and
//// outputs stay, also where they hold what a person typed, like the comments,
//// decisions and notes of cards that `tasks` returns.

import gleam/bool
import gleam/dynamic/decode
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import history
import hub/memory_consent
import hub/personal_tools
import hub/question_api
import hub/summary_evidence.{type Action}
import hub/team_board/shared
import pog

/// All limits count code points.
const digest_limit = 16_000

/// Room for the note around the actions.
const frame = 300

const name_limit = 100

const arguments_limit = 400

const output_limit = 600

const mark = " …(cut)… "

pub fn read(
  database: pog.Connection,
  turn_id: String,
) -> Result(List(Action), history.Refusal) {
  history.read_reported(database, turn_id, None)
  |> result.map(summary_evidence.actions)
}

/// Of several turns, in the order of the turns.
pub fn read_all(
  database: pog.Connection,
  turn_ids: List(String),
) -> Result(List(Action), history.Refusal) {
  list.try_map(turn_ids, read(database, _)) |> result.map(list.flatten)
}

/// Stands for the result and what was done for it. Outputs carry timings and
/// call ids are new in every turn, so neither is a part of it.
pub fn evidence_digest(answer: String, actions: List(Action)) -> String {
  case actions {
    [] -> shared.digest([answer])
    _ -> {
      let done =
        json.array(actions, fn(action) {
          json.array(
            [action.tool, action.arguments, action.outcome],
            json.string,
          )
        })
      shared.digest([answer, json.to_string(done)])
    }
  }
}

/// The newest actions that fit, oldest first: those of the earlier cycles,
/// then those of the judged turn.
pub fn render(earlier: List(Action), judged: List(Action)) -> String {
  let actions =
    list.append(
      list.map(earlier, entry(_, "earlier")),
      list.map(judged, entry(_, "judged")),
    )
  let #(kept, _) =
    list.fold_until(list.reverse(actions), #([], frame), fn(found, entry) {
      let used = found.1 + size(json.to_string(entry)) + 1
      case used > digest_limit {
        True -> list.Stop(found)
        False -> list.Continue(#([entry, ..found.0], used))
      }
    })
  let omitted = list.length(actions) - list.length(kept)
  let note = case actions, omitted {
    [], _ -> "no tool actions were recorded"
    _, 0 -> "every recorded tool action of the attempt"
    _, _ -> "the digest is cut: older actions are omitted"
  }
  json.object([
    #("note", json.string(note)),
    #("omitted_older_actions", json.int(omitted)),
    #("actions", json.preprocessed_array(kept)),
  ])
  |> json.to_string
}

fn entry(action: Action, cycle: String) -> Json {
  let output = case action.output {
    None -> json.null()
    Some(text) -> json.string(shown_output(action.tool, text))
  }
  json.object([
    #("cycle", json.string(cycle)),
    #("tool", json.string(head(action.tool, name_limit))),
    #("arguments", json.string(head(shown_arguments(action), arguments_limit))),
    #("outcome", json.string(action.outcome)),
    #("output", output),
  ])
}

/// The other results of `ask` are words of the hub, and the judge has to know
/// that nobody answered.
fn shown_output(tool: String, output: String) -> String {
  let answered =
    tool == question_api.tool
    && string.starts_with(output, question_api.answered_prefix)
  case answered, tool == personal_tools.search {
    True, _ -> "the person did answer; the text of the answer is not shown"
    False, True -> "the output of session_search is not shown"
    False, False -> ends(output, output_limit)
  }
}

/// The quote of `conversation_mode` is the words of a person: only the mode
/// stays.
fn shown_arguments(action: Action) -> String {
  use <- bool.guard(action.tool != memory_consent.mode_tool, action.arguments)
  let mode = {
    use mode <- decode.field("mode", decode.string)
    decode.success(mode)
  }
  case json.parse(action.arguments, mode) {
    Ok("ask" as mode)
    | Ok("limited" as mode)
    | Ok("full" as mode)
    | Ok("yolo" as mode)
    | Ok("normal" as mode) ->
      json.to_string(json.object([#("mode", json.string(mode))]))
    Ok(_) | Error(_) -> "the arguments are not shown"
  }
}

fn size(text: String) -> Int {
  list.length(string.to_utf_codepoints(text))
}

fn head(text: String, limit: Int) -> String {
  let points = string.to_utf_codepoints(text)
  case list.length(points) > limit {
    False -> text
    True ->
      string.from_utf_codepoints(list.take(points, limit - size(mark))) <> mark
  }
}

/// A test summary stands at the end, so both ends stay.
fn ends(text: String, limit: Int) -> String {
  let points = string.to_utf_codepoints(text)
  let length = list.length(points)
  case length > limit {
    False -> text
    True -> {
      let room = limit - size(mark)
      let first = room / 2
      string.from_utf_codepoints(list.take(points, first))
      <> mark
      <> string.from_utf_codepoints(list.drop(points, length - room + first))
    }
  }
}
