//// Schedule history and explicit actions of the person who saved it.

import audit
import gleam/dict.{type Dict}
import gleam/http.{type Method, Delete, Get, Post, Put}
import gleam/http/request
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/access
import hub/context.{type Context}
import hub/key_answers
import hub/person_answers
import hub/read_scope
import hub/record
import hub/reply
import hub/team_scope
import hub/triggers_api
import manual_schedules
import people.{type Person}
import session_queue
import sessions
import triggers
import wisp.{type Request, type Response}

pub fn routes() -> List(
  #(
    Method,
    List(String),
    fn(Request, Context, Person, List(String)) -> Response,
  ),
) {
  let path = ["triggers", "{id}", "runs"]
  [
    #(Get, ["triggers"], triggers_api.index),
    #(Post, ["triggers"], triggers_api.create),
    #(Delete, ["triggers", "{id}"], triggers_api.remove),
    #(Put, ["triggers", "{id}", "paused"], triggers_api.pause),
    #(Get, path, history),
    #(Post, path, start),
    #(Post, ["triggers", "{id}", "runs", "{run_id}", "stop"], stop),
  ]
}

fn with_schedule(
  context: Context,
  person: Person,
  id: String,
  run: fn() -> Response,
) -> Response {
  case manual_schedules.owned(context.database, person.id, id) {
    Ok(Some(schedule)) ->
      case schedule.team {
        None -> run()
        Some(team) -> {
          use scope <- team_scope.require(context, person, team)
          run() |> read_scope.of(scope)
        }
      }
    Ok(None) -> reply.problem("unknown_trigger", 404)
    Error(failure) -> key_answers.not_stored(failure)
  }
}

fn start(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  case values, request.get_header(request, "idempotency-key") {
    [id], Ok(key) -> {
      use <- with_schedule(context, person, id)
      case session_queue.valid_request_key(key) {
        True -> enqueue(context, person, id, key)
        False -> reply.refuse(sessions.InvalidRequestKey)
      }
    }
    [_], Error(Nil) -> reply.refuse(sessions.InvalidRequestKey)
    _, _ -> wisp.not_found()
  }
}

fn enqueue(
  context: Context,
  person: Person,
  id: String,
  key: String,
) -> Response {
  case manual_schedules.enqueue(context.database, person.id, id, key) {
    Ok(#(run, fresh)) -> {
      case fresh {
        False -> Nil
        True ->
          record.keep(
            context,
            record.action(
              audit.Person(person.id),
              None,
              "trigger.run_now",
              "trigger/" <> id,
              audit.Allowed,
            ),
          )
      }
      reply.ok([#("id", json.string(run))], 202)
    }
    Error(manual_schedules.UnknownSchedule) ->
      reply.problem("unknown_trigger", 404)
    Error(manual_schedules.PausedSchedule) ->
      reply.problem("schedule_paused", 409)
    Error(manual_schedules.NeedsEvent) ->
      reply.problem("event_payload_required", 409)
    Error(manual_schedules.BoundedLoop) ->
      reply.problem("loop_run_not_allowed", 409)
    Error(manual_schedules.NotStored(failure)) ->
      key_answers.not_stored(failure)
  }
}

fn stop(
  _request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  case values {
    [id, run] -> {
      use <- with_schedule(context, person, id)
      case manual_schedules.target(context.database, person.id, id, run) {
        Ok(manual_schedules.UnknownRun) -> reply.problem("unknown_run", 404)
        Ok(manual_schedules.NotAdmitted) ->
          reply.problem("run_not_started", 409)
        Ok(manual_schedules.Admitted(session, sequence)) ->
          stop_opening(context, person, #(session, sequence))
          |> key_answers.either
        Error(failure) -> key_answers.not_stored(failure)
      }
    }
    _ -> wisp.not_found()
  }
}

fn stop_opening(
  context: Context,
  person: Person,
  receipt: #(String, Int),
) -> Result(Response, Response) {
  use allowed <- result.try(
    access.may_read_session(context, person, receipt.0)
    |> result.map_error(fn(reason) {
      case reason {
        access.RightsNotRead(refusal) -> person_answers.refused(refusal)
        access.JournalNotRead(_)
        | access.KeyNotRead(_)
        | access.PersonNotChecked
        | access.NotRecorded(_) -> reply.problem("try_again", 503)
      }
    }),
  )
  case allowed {
    False -> Error(reply.refuse(sessions.UnknownSession))
    True -> {
      use openings <- result.try(
        session_queue.opening_states(context.database, [receipt])
        |> result.map_error(key_answers.not_stored),
      )
      case dict.get(openings, receipt) {
        Error(Nil) -> Error(reply.problem("unknown_run", 404))
        Ok(opening) ->
          case opening.turn_id {
            None -> Error(reply.problem("run_not_started", 409))
            Some(turn_id) -> {
              use stopped <- result.map(
                sessions.stop_turn(
                  context.turns,
                  session_id: receipt.0,
                  turn_id:,
                )
                |> result.map_error(reply.refuse),
              )
              let state = case stopped {
                sessions.StopAsked -> "stopping"
                sessions.StoppedNow -> "stopped"
              }
              reply.ok([#("state", json.string(state))], 200)
            }
          }
      }
    }
  }
}

fn history(
  _request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  case values {
    [id] -> {
      use <- with_schedule(context, person, id)
      let answer = {
        use past <- result.try(
          triggers.history(context.database, person_id: person.id, id:)
          |> result.map_error(key_answers.not_stored),
        )
        let receipts =
          list.filter_map(past, fn(run) {
            run.manual
            |> option.then(fn(manual) { manual.receipt })
            |> option.to_result(Nil)
          })
        use openings <- result.map(
          session_queue.opening_states(context.database, receipts)
          |> result.map_error(key_answers.not_stored),
        )
        reply.ok([#("runs", json.array(past, run_view(openings, _)))], 200)
      }
      key_answers.either(answer)
    }
    _ -> wisp.not_found()
  }
}

fn run_view(
  openings: Dict(#(String, Int), session_queue.Opening),
  run: triggers.Run,
) -> Json {
  let outcome = case run.outcome {
    None -> [#("state", json.string("due"))]
    Some(triggers.Sent(conversation:)) -> [
      #("state", json.string("sent")),
      #("conversation", json.string(conversation)),
    ]
    Some(triggers.Refused(note:)) -> [
      #("state", json.string("refused")),
      #("note", json.string(note)),
    ]
  }
  let delivery = case run.delivery {
    None -> []
    Some(triggers.Pending(note: "")) -> delivered("waiting", [])
    Some(triggers.Pending(note:)) ->
      delivered("waiting", [#("delivery_note", json.string(note))])
    Some(triggers.Delivered) -> delivered("delivered", [])
    Some(triggers.Silent) -> delivered("quiet", [])
    Some(triggers.Failed(note:)) ->
      delivered("failed", [#("delivery_note", json.string(note))])
  }
  let manual = case run.manual {
    None -> []
    Some(manual) -> {
      let state =
        option.then(manual.receipt, fn(receipt) {
          dict.get(openings, receipt)
          |> result.map(fn(opening) { opening.state })
          |> option.from_result
        })
      [#("id", json.string(manual.id)), ..turn_view(state)]
    }
  }
  json.object(
    list.flatten([
      [#("planned_at", key_answers.time(run.planned_at))],
      outcome,
      delivery,
      manual,
    ]),
  )
}

fn turn_view(state: Option(String)) -> List(#(String, Json)) {
  case state {
    None -> [#("can_stop", json.bool(False))]
    Some(state) -> [
      #("can_stop", json.bool(state == "running" || state == "waiting")),
      #("turn_state", json.string(state)),
    ]
  }
}

fn delivered(
  state: String,
  note: List(#(String, Json)),
) -> List(#(String, Json)) {
  [#("delivery", json.string(state)), ..note]
}
