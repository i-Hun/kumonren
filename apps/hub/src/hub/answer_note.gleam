//// What the hub adds to the stored answer of a turn: questions that nobody
//// answered and how its plans ended. It writes this itself,
//// so no model can leave it out.

import approval_batches
import gleam/dict
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/answer
import hub/mcp/free_call
import hub/model_receipt
import hub/plan_reason
import hub/question_api
import hub/reply
import hub/send_record
import mcp_plans
import pog
import questions
import sessions
import wisp.{type Response}

/// The facts behind the hub's notes. A messenger can render these separately
/// without ever translating a line of the agent's own answer.
pub type Note {
  Spare(model: String)
  /// A spare, or another model of a chain, made only an earlier step.
  SpareStep(model: String)
  Unanswered(questions.Lapse)
  Plan(mcp_plans.PlanEnd)
}

pub fn english(note: Note) -> String {
  case note {
    Spare(name) -> model_receipt.line(name)
    SpareStep(name) -> model_receipt.step_line(name)
    Unanswered(question) -> lapse(question)
    Plan(end) -> mcp_plans.end_to_string(end)
  }
}

/// The lines to add. Nothing changes them once the turn has ended, so a repeat and
/// a replay get the same ones.
pub fn lines(
  database: pog.Connection,
  turn_id: String,
) -> Result(List(String), Response) {
  details(database, [turn_id])
  |> result.map(fn(notes) { list.map(notes(turn_id), english) })
}

/// The notes of each of these turns.
fn details(
  database: pog.Connection,
  turn_ids: List(String),
) -> Result(fn(String) -> List(Note), Response) {
  use lapses <- result.try(
    questions.lapsed(database, turn_ids)
    |> result.map_error(question_api.failed),
  )
  use ends <- result.try(
    mcp_plans.plan_ends(database, turn_ids)
    |> result.map_error(free_call.refused),
  )
  let asked = fn(plan: #(String, mcp_plans.PlanEnd)) {
    send_record.request_id(plan.0, { plan.1 }.list_id)
  }
  // Of a plan that asked nobody the person knows nothing.
  use used <- result.map(case ends {
    [] -> Ok([])
    _ ->
      approval_batches.used(database, list.map(ends, asked))
      |> result.map_error(question_api.failed)
  })
  let allowed = list.filter(ends, fn(plan) { list.contains(used, asked(plan)) })
  fn(turn_id) {
    list.append(
      list.key_filter(lapses, turn_id) |> list.map(Unanswered),
      list.key_filter(allowed, turn_id) |> list.map(Plan),
    )
  }
}

/// The lines about models that stood in for the one of the turn. An executor's
/// sends are in the journal of its lead.
pub fn disclosure(
  database: pog.Connection,
  turn: String,
) -> Result(List(String), Response) {
  use events <- result.try(
    model_receipt.journal(database, turn)
    |> result.map_error(fn(_) {
      reply.problem("model_receipt_unavailable", 503)
    }),
  )
  model_receipt.backups(events, turn)
  |> result.map(model_receipt.lines)
  |> result.map_error(fn(_) { reply.defect("missing model reservation") })
}

/// Checked personal answers and comparisons are always objects. Only the
/// hub can write this envelope: the checked original followed by the lines
/// for the person. Neither replay nor context has to edit answer text.
pub fn store(
  original: String,
  model: List(String),
  notes: List(String),
) -> String {
  case model {
    [] -> add(original, notes)
    _ ->
      json.array([original, ..list.append(model, notes)], json.string)
      |> json.to_string
  }
}

pub fn read(stored: String) -> #(String, List(String)) {
  case stored {
    "[" <> _ ->
      case json.parse(stored, decode.list(decode.string)) {
        Ok([original, line, ..rest]) -> #(original, [line, ..rest])
        Ok(_) | Error(_) -> #(stored, [])
      }
    _ -> #(stored, [])
  }
}

pub fn present(stored: String) -> String {
  let #(original, lines) = read(stored)
  add(original, lines)
}

pub fn original(stored: String) -> String {
  read(stored).0
}

pub type Display {
  Display(original: String, notes: List(Note))
}

pub fn for_display(
  database: pog.Connection,
  turn: String,
  stored: String,
) -> Result(Display, Response) {
  use facts <- result.map(facts(database, [#(turn, stored)]))
  display(turn, stored, facts)
}

/// `for_display` for many ended turns, each with its stored answer.
pub fn all_for_display(
  database: pog.Connection,
  answers: List(#(String, String)),
) -> Result(List(#(String, Display)), Response) {
  use facts <- result.map(facts(database, answers))
  use #(turn, stored) <- list.map(answers)
  #(turn, display(turn, stored, facts))
}

fn display(
  turn: String,
  stored: String,
  facts: fn(String) -> List(Note),
) -> Display {
  let #(body, lines) = read(stored)
  separate(body, lines, facts(turn))
}

/// Look up facts only for answers that can contain an inline note or have
/// additional lines in the hub's envelope. Never infer facts from model text.
fn facts(
  database: pog.Connection,
  answers: List(#(String, String)),
) -> Result(fn(String) -> List(Note), Response) {
  let noted =
    list.filter(answers, fn(answer) {
      let #(body, lines) = read(answer.1)
      case lines {
        [] ->
          string.starts_with(body, "{\"text\":\"No answer to ")
          || string.starts_with(body, "{\"text\":\"The plan ")
          || string.contains(body, "\"note\":")
        _ -> models(lines).1 != []
      }
    })
  case noted {
    [] -> Ok(fn(_) { [] })
    _ -> details(database, list.map(noted, fn(answer) { answer.0 }))
  }
}

/// Only a round trip through the recorded facts can remove an inline note.
/// A primary answer quoting a spare disclosure has no envelope.
pub fn separate(
  body: String,
  lines: List(String),
  facts: List(Note),
) -> Display {
  case lines, facts {
    [], [] -> Display(body, [])
    [], _ -> {
      let saved = list.map(facts, english)
      let original = remove(body, saved)
      case add(original, saved) == body {
        True -> Display(original, facts)
        False -> Display(body, [])
      }
    }
    _, _ -> {
      let #(models, _) = models(lines)
      let notes = list.append(models, facts)
      case models != [] && list.map(notes, english) == lines {
        True -> Display(body, notes)
        False -> Display(add(body, lines), [])
      }
    }
  }
}

/// The notes about models with which the hub's lines begin, and the lines after
/// them.
fn models(lines: List(String)) -> #(List(Note), List(String)) {
  let #(told, rest) =
    list.split_while(lines, fn(line) { model_receipt.told(line) != None })
  let notes =
    list.filter_map(told, fn(line) {
      model_receipt.told(line) |> option.to_result(Nil)
    })
    |> list.map(fn(told) {
      case told {
        model_receipt.Answer(model) -> Spare(model)
        model_receipt.Step(model) -> SpareStep(model)
      }
    })
  #(notes, rest)
}

/// Old clients still receive `answer` exactly as before. Only duplicate
/// the checked JSON when the client needs to render the hub's lines separately.
pub fn presentation(display: Display) -> Option(json.Json) {
  case display.notes {
    [] -> None
    notes ->
      Some(
        json.object([
          #("original", json.string(display.original)),
          #("notes", json.array(notes, note_json)),
        ]),
      )
  }
}

fn note_json(note: Note) -> json.Json {
  case note {
    Spare(model) ->
      json.object([
        #("kind", json.string("spare")),
        #("model", json.string(model)),
      ])
    SpareStep(model) ->
      json.object([
        #("kind", json.string("spare_step")),
        #("model", json.string(model)),
      ])
    Unanswered(lapse) ->
      json.object([
        #("kind", json.string("unanswered")),
        #("question", json.string(lapse.text)),
        #("fallback", json.string(lapse.fallback)),
      ])
    Plan(end) ->
      json.object([
        #("kind", json.string("plan")),
        #("calls", json.int(end.calls)),
        #("done", json.int(end.done)),
        #("tool", json.string(end.tool)),
        #("reason", case end.stopped {
          "" -> json.null()
          why -> plan_reason.read(why) |> plan_reason.to_json
        }),
      ])
  }
}

fn lapse(lapse: questions.Lapse) -> String {
  "No answer to \""
  <> string.replace(lapse.text, "\n", " ")
  <> "\" came in time, so I went on with: "
  <> lapse.fallback
  <> "."
}

/// The stored answer with these lines. A personal answer starts with them, so that
/// a cut of a long answer keeps them. Another answer gets the field `note`.
pub fn add(stored: String, lines: List(String)) -> String {
  case lines {
    [] -> stored
    _ -> {
      let note = string.join(lines, "\n")
      case answer.personal(stored) {
        Ok(text) -> personal(note <> "\n\n" <> text)
        Error(_) -> set(stored, dict.insert(_, "note", json.string(note)))
      }
    }
  }
}

/// The answer as the engine gave it, for a replay of its turn.
pub fn remove(stored: String, lines: List(String)) -> String {
  case lines {
    [] -> stored
    _ ->
      case answer.personal(stored) {
        Ok(text) -> {
          let prefix = string.join(lines, "\n") <> "\n\n"
          case string.starts_with(text, prefix) {
            True -> personal(string.drop_start(text, string.length(prefix)))
            False -> stored
          }
        }
        Error(_) -> set(stored, dict.delete(_, "note"))
      }
  }
}

/// The end of a turn as its engine gave it: a replay compares with this.
pub fn as_the_engine_ended(
  state: sessions.State,
  lines: List(String),
) -> sessions.State {
  case state {
    sessions.Done(answer:, private_draft:) -> {
      let checked = case read(answer) {
        #(body, []) -> remove(body, lines)
        #(body, [_, ..]) -> body
      }
      sessions.Done(checked, private_draft)
    }
    sessions.Running
    | sessions.Waiting
    | sessions.Stopping
    | sessions.Stopped
    | sessions.Failed(_) -> state
  }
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
