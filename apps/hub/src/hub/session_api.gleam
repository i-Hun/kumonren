//// Routes of the user: send a message, stop its turn and read a session.

import gleam/dict.{type Dict}
import gleam/dynamic/decode
import gleam/http/request
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/agent_choice
import hub/answer_note
import hub/approval_api
import hub/context.{type Context}
import hub/conversation_activity
import hub/file_api
import hub/mcp/free_call
import hub/message_intake
import hub/person_stop
import hub/question_api
import hub/reply
import hub/shared_conversation
import hub/steps.{type Trace}
import hub/steps_json
import hub/stored_model
import hub/turn_wait
import hub/written_agent
import mcp_plans
import questions
import session_activity
import sessions
import storage
import usage
import wisp.{type Request, type Response}

/// The route supplies the owner, name and authenticated source of private input.
pub fn accept_message(
  request: Request,
  context: Context,
  session_id: String,
  sandbox_name: String,
  own: Option(#(String, String, Bool)),
) -> Response {
  let key = request.get_header(request, "idempotency-key") |> result.unwrap("")
  use body <- wisp.require_json(request)
  let decoder = {
    use text <- decode.field("text", decode.string)
    use agent <- decode.optional_field(
      "agent",
      None,
      decode.optional(decode.string),
    )
    use files <- decode.optional_field("files", [], decode.list(decode.string))
    use model <- decode.optional_field(
      "model",
      None,
      decode.map(decode.string, Some),
    )
    decode.success(#(text, files, agent, model))
  }
  case decode.run(body, decoder) {
    Error(_) -> reply.problem("invalid_body", 422)
    Ok(#(text, files, agent, model)) -> {
      let origin =
        option.map(own, fn(p) {
          message_intake.Private(p.0, p.1, text, first_party: p.2)
        })
      use body <- file_api.named(context, session_id, text, files)
      accept(context, session_id, sandbox_name, key, body, agent, model, origin)
    }
  }
}

/// Store the message together with any model or written agent choice.
pub fn accept(
  context: Context,
  session_id: String,
  sandbox_name: String,
  request_key: String,
  text: String,
  agent: Option(String),
  model: Option(String),
  origin: Option(message_intake.Private),
) -> Response {
  use choose <- agent_choice.choose(context, session_id, agent)
  let selection = message_intake.Interactive(model)
  let choice = message_intake.Choice(selection, choose, origin)
  let send = context.accept_with_choice
  let accepted = send(session_id, request_key, text, sandbox_name, choice)
  case accepted {
    Ok(sessions.Accepted(sequence:)) -> receipt(sequence, reply.Applied)
    Ok(sessions.Replayed(sequence:)) -> receipt(sequence, reply.Replayed)
    Error(refusal) -> reply.refuse(refusal)
  }
}

fn receipt(sequence: Int, effect: reply.Effect) -> Response {
  reply.ok([#("sequence", json.int(sequence)), reply.replayed(effect)], 202)
}

pub fn stop_turn(
  context: Context,
  session_id: String,
  turn_id: String,
) -> Response {
  case person_stop.stop_turn(context, session_id, turn_id) {
    Ok(sessions.StopAsked) -> reply.ok(state(sessions.Stopping), 200)
    Ok(sessions.StoppedNow) -> reply.ok(state(sessions.Stopped), 200)
    Error(refusal) -> reply.refuse(refusal)
  }
}

/// The route checked that the person owns this session and its private draft.
pub fn read_session(
  context: Context,
  session_id: String,
  name: String,
) -> Response {
  use entries <- with_session(context, session_id)
  let turns =
    list.map(entries, fn(priced) { priced.entry.turn }) |> option.values
  use model <- with_model(context, session_id, turns)
  use channel <- shared_conversation.channel(context.database, session_id)
  case written_agent.of_conversation(context, session_id) {
    Error(_) -> reply.problem("try_again", 503)
    Ok(agent) ->
      case steps.read(context, turns) {
        Ok(traces) -> {
          use <- seen(context, session_id, entries)
          session(name, channel, agent, model, entries, traces)
        }
        Error(response) -> response
      }
  }
}

/// Mark only the news returned by this read as seen.
fn seen(
  context: Context,
  session_id: String,
  entries: List(Priced),
  next: fn() -> Response,
) -> Response {
  case news(entries) {
    None -> next()
    Some(news) ->
      case session_activity.mark_seen(context.database, session_id, news) {
        Ok(Nil) -> next()
        Error(storage.Unavailable) -> reply.problem("try_again", 503)
        Error(storage.Constraint(name:)) -> reply.defect("seen: " <> name)
        Error(storage.Defect(detail:)) -> reply.defect("seen: " <> detail)
      }
  }
}

/// News of the running turn, or of the latest message if none is running.
fn news(entries: List(Priced)) -> Option(String) {
  let turns =
    list.filter_map(entries, fn(priced) {
      option.to_result(priced.entry.turn, Nil)
      |> result.map(fn(turn) { #(priced, turn.turn_id, phase(turn.state)) })
    })
  let running =
    list.find(turns, fn(turn) {
      case turn.2 {
        session_activity.Running
        | session_activity.Waiting
        | session_activity.Stopping -> True
        session_activity.Stopped
        | session_activity.Done
        | session_activity.Failed -> False
      }
    })
  case result.lazy_or(running, fn() { list.last(turns) }) {
    Error(Nil) -> None
    Ok(#(priced, turn_id, phase)) ->
      conversation_activity.news(
        phase,
        turn_id,
        option.map(priced.card, fn(card) { card.question.request_id }),
        option.map(priced.question, fn(question) { question.id }),
      )
  }
}

fn phase(state: sessions.State) -> session_activity.Phase {
  case state {
    sessions.Running -> session_activity.Running
    sessions.Waiting -> session_activity.Waiting
    sessions.Stopping -> session_activity.Stopping
    sessions.Stopped -> session_activity.Stopped
    sessions.Done(..) -> session_activity.Done
    sessions.Failed(_) -> session_activity.Failed
  }
}

/// History stays readable when its model is no longer offered.
fn with_model(
  context: Context,
  session_id: String,
  turns: List(sessions.Turn),
  render: fn(Option(String)) -> Response,
) -> Response {
  case
    stored_model.with_turns(context.database, session_id, fn() { Ok(turns) })
  {
    Ok(name) -> render(name)
    Error(refusal) -> reply.refuse(refusal)
  }
}

/// Reads the messages with their costs and cards for `render`.
fn with_session(
  context: Context,
  session_id: String,
  render: fn(List(Priced)) -> Response,
) -> Response {
  case sessions.read_session(context.turns, session_id:) {
    Error(refusal) -> reply.refuse(refusal)
    Ok(entries) ->
      case with_costs(context, entries) {
        Error(storage.Unavailable) -> reply.problem("try_again", 503)
        Error(storage.Constraint(name:)) -> reply.defect("cost: " <> name)
        Error(storage.Defect(detail:)) -> reply.defect("cost: " <> detail)
        Ok(priced) ->
          case list.try_map(priced, with_card(context, _)) {
            Error(response) -> response
            Ok(priced) -> render(priced)
          }
      }
  }
}

type Priced {
  Priced(
    entry: sessions.Entry,
    cost: usage.TurnCost,
    card: Option(approval_api.Card),
    question: Option(questions.Question),
    look: Option(#(String, String)),
    detail: Option(#(String, json.Json)),
  )
}

fn with_costs(
  context: Context,
  entries: List(sessions.Entry),
) -> Result(List(Priced), storage.Failure) {
  let turns = list.map(entries, fn(entry) { entry.turn }) |> option.values
  let turn_ids = list.map(turns, fn(turn) { turn.turn_id })
  use costs <- result.map(context.turn_costs(turn_ids))
  let costs = dict.from_list(costs)
  use entry <- list.map(entries)
  let cost = case entry.turn {
    None -> Error(Nil)
    Some(turn) -> dict.get(costs, turn.turn_id)
  }
  // Without requests a turn costs nothing.
  let cost = result.unwrap(cost, usage.TurnCost(0, 0))
  Priced(entry, cost, None, None, None, None)
}

fn with_card(context: Context, priced: Priced) -> Result(Priced, Response) {
  let turn = priced.entry.turn
  use detail <- result.try(steps_json.detail(context.database, turn))
  let priced = Priced(..priced, detail:)
  case turn {
    None -> Ok(priced)
    Some(sessions.Turn(turn_id:, state:)) ->
      case state {
        sessions.Waiting -> {
          use card <- result.try(
            approval_api.card(context, turn_id)
            |> result.map_error(reply.approvals_failed),
          )
          use question <- result.try(
            questions.open(context.database, turn_id)
            |> result.map_error(question_api.failed),
          )
          use look <- result.try(
            mcp_plans.next_look(context.database, turn_id)
            |> result.map_error(free_call.refused),
          )
          use look <- result.map(
            turn_wait.shown(context.database, turn_id, look)
            |> result.replace_error(reply.problem("try_again", 503)),
          )
          Priced(..priced, card:, question:, look:)
        }
        sessions.Running
        | sessions.Stopping
        | sessions.Stopped
        | sessions.Done(..)
        | sessions.Failed(_) -> Ok(priced)
      }
  }
}

fn session(
  name: String,
  channel: Option(String),
  agent: Option(String),
  model: Option(String),
  entries: List(Priced),
  traces: Dict(String, Trace),
) -> Response {
  let total =
    list.fold(entries, usage.TurnCost(0, 0), fn(total, priced) {
      usage.TurnCost(
        total.settled_micro + priced.cost.settled_micro,
        total.held_micro + priced.cost.held_micro,
      )
    })
  reply.ok(
    [
      #("session_id", json.string(name)),
      #("channel", json.nullable(channel, json.string)),
      #("agent", json.nullable(agent, json.string)),
      #("model", json.nullable(model, json.string)),
      #("messages", json.array(entries, message(_, traces))),
      #("cost", steps_json.cost(total)),
    ],
    200,
  )
}

fn message(priced: Priced, traces: Dict(String, Trace)) -> json.Json {
  let Priced(entry, spent, card, question, look, detail) = priced
  let asks =
    option.values([
      detail,
      option.map(card, fn(card) { #("approval", approval_api.to_json(card)) }),
      option.map(question, fn(question) {
        #("question", question_api.card_json(question))
      }),
      option.map(look, fn(look) { #(look.0, json.string(look.1)) }),
    ])
  let transcript =
    option.values([
      option.map(entry.copied, fn(answer) {
        #("copied_answer", json.nullable(answer, json.string))
      }),
      case entry.copied_attachment {
        True -> Some(#("copied_attachment", json.bool(True)))
        False -> None
      },
      option.map(entry.answer_at, fn(sequence) {
        #("answer_at", json.int(sequence))
      }),
    ])
  json.object([
    #("sequence", json.int(entry.sequence)),
    #("text", json.string(entry.text)),
    #("waiting", json.bool(entry.waiting)),
    #("undone", json.bool(entry.undone)),
    #("cancelled", json.bool(entry.correction == Some(sessions.Cancelled))),
    #("correction_read", case entry.correction {
      None | Some(sessions.Cancelled) -> json.null()
      Some(sessions.Read) -> json.bool(True)
      Some(sessions.Unread) -> json.bool(False)
    }),
    #(
      "turn",
      json.nullable(entry.turn, fn(turn) {
        let trace =
          dict.get(traces, turn.turn_id)
          |> result.unwrap(steps.Trace(None, [], []))
        json.object(
          list.flatten([
            asks,
            [
              #("turn_id", json.string(turn.turn_id)),
              #("cost", steps_json.cost(spent)),
              ..steps_json.fields(trace)
            ],
            state(turn.state),
          ]),
        )
      }),
    ),
    ..transcript
  ])
}

fn state(state: sessions.State) -> List(#(String, json.Json)) {
  case state {
    sessions.Running -> [#("state", json.string("running"))]
    sessions.Waiting -> [#("state", json.string("waiting"))]
    sessions.Stopping -> [#("state", json.string("stopping"))]
    sessions.Stopped -> [#("state", json.string("stopped"))]
    sessions.Done(answer:, private_draft:) -> [
      #("state", json.string("done")),
      #("answer", json.string(answer_note.present(answer))),
      #("private_draft", json.string(private_draft)),
    ]
    sessions.Failed(code:) -> [
      #("state", json.string("failed")),
      #("code", json.string(code)),
    ]
  }
}
