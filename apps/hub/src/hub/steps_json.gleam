//// What the public API tells of the work of a turn: a summary in its
//// conversation, and its steps.

import audit
import gleam/dict.{type Dict}
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/answer_note
import hub/context.{type Context}
import hub/reply
import hub/skill_suggestion
import hub/steps
import hub/written_agent
import model_routes
import pog
import sessions
import storage
import turn_calls
import turn_journals
import turn_progress
import usage
import wisp

const shown_characters = 500

/// What the public API tells of each of these turns beside its state and cost,
/// by turn id. The steps themselves have a route of their own.
pub fn read(
  context: Context,
  turns: List(sessions.Turn),
) -> Result(fn(String) -> List(#(String, Json)), wisp.Response) {
  let database = context.database
  let ids = list.map(turns, fn(turn) { turn.turn_id })
  use details <- result.try(details(database, turns))
  result.map_error(
    {
      use events <- result.try(turn_journals.count(
        database,
        ids,
        steps.step_kinds,
      ))
      use calls <- result.try(turn_calls.count(database, ids))
      use agents <- result.try(turn_journals.first(
        database,
        ids,
        written_agent.kind,
      ))
      use models <- result.try(turn_journals.models(
        database,
        ids,
        model_routes.backup_ids,
      ))
      use offers <- result.map(turn_calls.answered_with(
        database,
        ids,
        "skills",
        skill_suggestion.shown,
      ))
      fn(turn_id) {
        let count = fn(counts) { dict.get(counts, turn_id) |> result.unwrap(0) }
        let models = dict.get(models, turn_id) |> result.unwrap([])
        let spare = list.filter(models, fn(model) { model.1 })
        let agent =
          dict.get(agents, turn_id)
          |> option.from_result
          |> option.then(fn(pin) { agent_version(pin.event) })
        let offers = dict.get(offers, turn_id) |> result.unwrap([])
        let names = json.array(_, fn(model: #(String, Bool)) {
          json.string(model.0)
        })
        list.append(
          dict.get(details, turn_id)
            |> result.map(list.wrap)
            |> result.unwrap([]),
          [
            #("agent", json.nullable(agent, json.string)),
            #("models", names(models)),
            #("spare_models", names(spare)),
            #("step_count", json.int(count(events) + count(calls))),
            #(
              "suggestions",
              list.filter_map(offers, fn(arguments) {
                skill_suggestion.of_call(arguments) |> option.to_result(Nil)
              })
                |> json.array(suggestion),
            ),
          ],
        )
      }
    },
    not_read,
  )
}

fn agent_version(pin: audit.Event) -> Option(String) {
  case steps.code(pin, "scope"), steps.code(pin, "name") {
    Some(scope), Some(name) ->
      case dict.get(pin.facts, "version") {
        Ok(audit.Number(version)) ->
          Some(scope <> "/" <> name <> ":" <> int.to_string(version))
        Ok(audit.Code(_)) | Error(Nil) -> None
      }
    _, _ -> None
  }
}

pub fn not_read(failure: storage.Failure) -> wisp.Response {
  case failure {
    storage.Unavailable -> reply.problem("try_again", 503)
    storage.Constraint(name:) -> reply.defect("steps: " <> name)
    storage.Defect(detail:) -> reply.defect("steps: " <> detail)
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

/// These steps of a turn with the start of their texts, cut in the database.
pub fn listed(
  database: pog.Connection,
  turn_id: String,
  page: List(steps.Numbered),
) -> Result(Json, storage.Failure) {
  let calls =
    list.filter_map(page, fn(one) {
      case one.step {
        steps.ToolCall(reply:, outcome:, ..) -> Ok(#(reply, outcome))
        steps.ModelCall(..) | steps.DocumentRead(..) | steps.Approval(..) ->
          Error(Nil)
      }
    })
  let replies = list.map(calls, fn(call) { call.0 }) |> list.unique
  let results =
    list.filter_map(calls, fn(call) {
      case call.1 {
        steps.Returned(result:) -> Ok(result)
        steps.StartedNoResult
        | steps.NoResultYet
        | steps.Held
        | steps.OutcomeUnknown
        | steps.NoResult -> Error(Nil)
      }
    })
  use requests <- result.try(turn_calls.requests(
    database,
    turn_id,
    replies,
    shown_characters,
  ))
  use results <- result.map(turn_calls.results(
    database,
    turn_id,
    results,
    shown_characters,
  ))
  json.array(page, step(_, requests, results))
}

fn cut(text: turn_calls.Cut) -> String {
  case text.characters > shown_characters {
    False -> text.text
    True ->
      text.text
      <> "… (cut: "
      <> int.to_string(shown_characters)
      <> " of "
      <> int.to_string(text.characters)
      <> " characters shown)"
  }
}

fn step(
  numbered: steps.Numbered,
  requests: Dict(#(Int, Int), #(String, turn_calls.Cut)),
  results: Dict(Int, turn_calls.Cut),
) -> Json {
  let fields = case numbered.step {
    steps.ModelCall(outcome:, spare:) ->
      list.append(model_call(outcome), [#("spare", json.bool(spare))])
    steps.ToolCall(reply:, place:, outcome:) -> {
      // Erased texts leave the call without a name.
      let #(name, arguments) = case dict.get(requests, #(reply, place)) {
        Ok(#(name, arguments)) -> #(name, cut(arguments))
        Error(Nil) -> #("", "")
      }
      let #(outcome, result) = tool_outcome(outcome, results)
      [
        #("kind", json.string("tool_call")),
        #("name", json.string(name)),
        #("arguments", json.string(arguments)),
        #("outcome", json.string(outcome)),
        #("result", json.nullable(result, json.string)),
      ]
    }
    steps.DocumentRead(name:) -> [
      #("kind", json.string("document_read")),
      #("name", json.string(name)),
    ]
    steps.Approval(kind:, tool:, person:) -> [
      #("kind", json.string("approval")),
      #("event", json.string(approval(kind))),
      #("tool", json.string(tool)),
      #("person", json.nullable(person, json.string)),
    ]
  }
  json.object([#("number", json.int(numbered.number)), ..fields])
}

/// The skill that the agent offers to the person, whole: what they keep is this
/// text.
fn suggestion(found: skill_suggestion.Suggestion) -> Json {
  json.object([
    #("name", json.string(found.name)),
    #("description", json.string(found.description)),
    #("skill_md", json.string(found.skill_md)),
  ])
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

fn tool_outcome(
  outcome: steps.ToolOutcome,
  results: Dict(Int, turn_calls.Cut),
) -> #(String, Option(String)) {
  case outcome {
    steps.Returned(result:) -> #(
      "returned",
      dict.get(results, result) |> option.from_result |> option.map(cut),
    )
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
