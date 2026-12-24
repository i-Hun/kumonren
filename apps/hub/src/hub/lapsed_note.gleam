//// When nobody answered a question of a turn, its stored answer says so
//// (ADR-0062). The hub writes this itself, so no model can leave it out.

import gleam/dict
import gleam/json
import gleam/list
import gleam/result
import gleam/string
import hub/answer
import questions
import sessions

/// The stored answer with one line for each lapse. A personal answer starts
/// with the lines, so that a cut of a long answer keeps them. Another answer
/// gets the field `note`.
pub fn add(stored: String, lapses: List(questions.Lapse)) -> String {
  case lapses {
    [] -> stored
    _ -> {
      let note = note(lapses)
      case answer.personal(stored) {
        Ok(text) -> personal(note <> "\n\n" <> text)
        Error(Nil) -> set(stored, dict.insert(_, "note", json.string(note)))
      }
    }
  }
}

/// The answer as the engine gave it, for a replay of its turn.
pub fn remove(stored: String, lapses: List(questions.Lapse)) -> String {
  case lapses {
    [] -> stored
    _ ->
      case answer.personal(stored) {
        Ok(text) -> {
          let prefix = note(lapses) <> "\n\n"
          case string.starts_with(text, prefix) {
            True -> personal(string.drop_start(text, string.length(prefix)))
            False -> stored
          }
        }
        Error(Nil) -> set(stored, dict.delete(_, "note"))
      }
  }
}

/// The end of a turn as its engine gave it: a replay compares with this.
pub fn as_the_engine_ended(
  state: sessions.State,
  lapses: List(questions.Lapse),
) -> sessions.State {
  case state {
    sessions.Done(answer:, private_draft:) ->
      sessions.Done(remove(answer, lapses), private_draft)
    sessions.Running
    | sessions.Waiting
    | sessions.Stopping
    | sessions.Stopped
    | sessions.Failed(_) -> state
  }
}

fn note(lapses: List(questions.Lapse)) -> String {
  list.map(lapses, fn(lapse) {
    "No answer to \""
    <> string.replace(lapse.text, "\n", " ")
    <> "\" came in time, so I went on with: "
    <> lapse.fallback
    <> "."
  })
  |> string.join("\n")
}

fn personal(text: String) -> String {
  json.object([#("text", json.string(text))]) |> json.to_string
}

/// Changes a field of an answer object. The keys stay sorted, as
/// `answer.normalize` writes them.
fn set(
  stored: String,
  change: fn(dict.Dict(String, json.Json)) -> dict.Dict(String, json.Json),
) -> String {
  json.parse(stored, answer.fields_decoder())
  |> result.map(fn(fields) { answer.object(change(fields)) |> json.to_string })
  |> result.unwrap(stored)
}
