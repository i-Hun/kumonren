//// The steps and the models of a turn for the public API.

import gleam/dict.{type Dict}
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/answer_note
import hub/context.{type Context}
import hub/reply
import hub/skill_suggestion
import hub/steps.{type Step, type Trace}
import pog
import sessions
import storage
import turn_progress
import usage
import wisp

const shown_characters = 500

/// What the public API tells of each of these turns, by turn id: its steps and
/// models, and a detail where there is one.
pub fn read(
  context: Context,
  turns: List(sessions.Turn),
) -> Result(fn(String) -> List(#(String, Json)), wisp.Response) {
  use traces <- result.try(steps.read(context, turns))
  use details <- result.map(details(context.database, turns))
  fn(turn_id) {
    let trace =
      dict.get(traces, turn_id) |> result.unwrap(steps.Trace(None, [], []))
    case dict.get(details, turn_id) {
      Ok(detail) -> [detail, ..fields(trace)]
      Error(Nil) -> fields(trace)
    }
  }
}

/// By turn id a progress warning while live, or the hub's disclosures after
/// completion. At most one turn of a conversation is live.
fn details(
  db: pog.Connection,
  turns: List(sessions.Turn),
) -> Result(Dict(String, #(String, Json)), wisp.Response) {
  let answers =
    list.filter_map(turns, fn(turn) {
      case turn.state {
        sessions.Done(answer:, ..) -> Ok(#(turn.turn_id, answer))
        sessions.Running
        | sessions.Waiting
        | sessions.Stopping
        | sessions.Stopped
        | sessions.Failed(_) -> Error(Nil)
      }
    })
  let live =
    list.filter(turns, fn(turn) {
      turn.state == sessions.Running || turn.state == sessions.Waiting
    })
  use displays <- result.try(answer_note.all_for_display(db, answers))
  use warnings <- result.map(
    list.try_map(live, fn(turn) {
      turn_progress.warning(db, turn.turn_id)
      |> result.map(fn(warning) { #(turn.turn_id, warning) })
      |> result.map_error(fn(reason) {
        case reason {
          storage.Unavailable -> reply.problem("try_again", 503)
          storage.Constraint(detail) | storage.Defect(detail) ->
            reply.defect("progress: " <> detail)
        }
      })
    }),
  )
  let presented =
    list.filter_map(displays, fn(display) {
      answer_note.presentation(display.1)
      |> option.map(fn(view) { #(display.0, #("presentation", view)) })
      |> option.to_result(Nil)
    })
  let warned =
    list.filter_map(warnings, fn(found) {
      option.map(found.1, fn(warning) { #(found.0, stall(warning)) })
      |> option.to_result(Nil)
    })
  dict.from_list(list.append(presented, warned))
}

fn stall(warning: turn_progress.Warning) -> #(String, Json) {
  let controls = case warning.reason {
    "no_progress" -> ["wait", "stop"]
    _ -> ["stop"]
  }
  #(
    "stall",
    json.object([
      #("reason", json.string(warning.reason)),
      #("step", json.string(warning.step)),
      #("controls", json.array(controls, json.string)),
    ]),
  )
}

fn cut(text: String) -> String {
  let length = string.length(text)
  case length > shown_characters {
    False -> text
    True ->
      string.slice(text, 0, shown_characters)
      <> "… (cut: "
      <> int.to_string(shown_characters)
      <> " of "
      <> int.to_string(length)
      <> " characters shown)"
  }
}

fn fields(trace: Trace) -> List(#(String, Json)) {
  [
    #("agent", json.nullable(trace.agent, json.string)),
    #("models", json.array(trace.models, json.string)),
    #("steps", json.array(trace.steps, step)),
  ]
}

fn step(step: Step) -> Json {
  let fields = case step {
    steps.ModelCall(outcome:, spare:) ->
      list.append(model_call(outcome), [#("spare", json.bool(spare))])
    steps.ToolCall(name:, arguments:, outcome:) -> {
      let suggested = suggestion(name, arguments, outcome)
      let #(outcome, result) = tool_outcome(outcome)
      let fields = [
        #("kind", json.string("tool_call")),
        #("name", json.string(cut(name))),
        #("arguments", json.string(cut(arguments))),
        #("outcome", json.string(outcome)),
        #("result", json.nullable(result, json.string)),
      ]
      list.append(fields, suggested)
    }
    steps.DocumentRead(name:) -> [
      #("kind", json.string("document_read")),
      #("name", json.string(cut(name))),
    ]
    steps.Approval(kind:, tool:, person:) -> [
      #("kind", json.string("approval")),
      #("event", json.string(approval(kind))),
      #("tool", json.string(cut(tool))),
      #("person", json.nullable(person, json.string)),
    ]
  }
  json.object(fields)
}

/// The skill that the step offers to the person, whole: what they keep is this
/// text, so it is not cut like the arguments.
fn suggestion(
  name: String,
  arguments: String,
  outcome: steps.ToolOutcome,
) -> List(#(String, Json)) {
  case name, outcome {
    "skills", steps.Returned(content:) if content == skill_suggestion.shown ->
      case skill_suggestion.of_call(arguments) {
        Some(found) -> [
          #(
            "suggestion",
            json.object([
              #("name", json.string(found.name)),
              #("description", json.string(found.description)),
              #("skill_md", json.string(found.skill_md)),
            ]),
          ),
        ]
        None -> []
      }
    _, steps.Returned(..)
    | _, steps.StartedNoResult
    | _, steps.NoResultYet
    | _, steps.Held
    | _, steps.OutcomeUnknown
    | _, steps.NoResult
    -> []
  }
}

/// The model that answered, or the one that was asked.
fn model_call(outcome: steps.ModelOutcome) -> List(#(String, Json)) {
  let #(model, outcome) = case outcome {
    steps.Answered(model:) -> #(model, "answered")
    steps.NoAnswerYet(asked:) -> #(asked, "not_yet")
    steps.AnswerUnknown(asked:) -> #(asked, "unknown")
    steps.NotSent(asked:) -> #(asked, "not_sent")
    steps.Refused(asked:) -> #(asked, "refused")
  }
  [
    #("kind", json.string("model_call")),
    #("model", json.string(model)),
    #("outcome", json.string(outcome)),
  ]
}

fn tool_outcome(outcome: steps.ToolOutcome) -> #(String, Option(String)) {
  case outcome {
    steps.Returned(content:) -> #("returned", Some(cut(content)))
    steps.StartedNoResult -> #("started", None)
    steps.NoResultYet -> #("not_yet", None)
    steps.Held -> #("held", None)
    steps.OutcomeUnknown -> #("unknown", None)
    steps.NoResult -> #("none", None)
  }
}

fn approval(kind: steps.ApprovalKind) -> String {
  case kind {
    steps.Asked -> "asked"
    steps.Approved -> "approved"
    steps.Denied -> "denied"
    steps.Used -> "used"
    steps.Cancelled -> "cancelled"
  }
}

/// Microdollars. `held_micro` is counted at the maximum: the price is unknown.
pub fn cost(spent: usage.TurnCost) -> json.Json {
  json.object([
    #("settled_micro", json.int(spent.settled_micro)),
    #("held_micro", json.int(spent.held_micro)),
  ])
}
