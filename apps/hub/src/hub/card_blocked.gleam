//// The agent says that it cannot finish its card. The card is blocked with the
//// reason when the turn ends; a final answer without this call finishes it.

import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{Some}
import gleam/result
import gleam/string
import hub/agent_powers
import hub/context.{type Context}
import hub/held_call.{type Call}
import hub/reply
import hub/send_reply
import hub/task_answer
import hub/task_delivery
import hub/team_board/shared
import pog
import sessions
import storage
import task_endings
import task_threads.{type Run}
import tasks
import wisp.{type Response}

pub const tool = agent_powers.card_blocked

/// Characters of a reason that the card keeps.
const longest = 4000

/// Offered to the turn that does a card of the agent: not to a chat, a
/// reviewer or a turn that works a step for somebody else.
pub fn of_claim(
  context: Context,
  turn_id: String,
  tools: List(String),
  next: fn(List(String)) -> Response,
) -> Response {
  case context.reports, cards(context.database, turn_id) {
    [_, ..], _ | [], Ok([]) -> next(tools)
    [], Ok([_, ..]) -> next([tool, ..tools])
    [], Error(reason) -> task_answer.refused(reason)
  }
}

/// The running cards of the agent that this turn does.
fn cards(
  db: pog.Connection,
  turn_id: String,
) -> Result(List(Run), tasks.Refusal) {
  use runs <- result.try(task_threads.active(db, turn_id))
  use found <- result.map(
    list.try_map(runs, fn(run) {
      use card <- result.map(tasks.get(tasks.postgres(db), run.board, run.task))
      let mine =
        card.assignee == Some(shared.agent)
        && card.status == tasks.Running
        && card.claim_no == run.claim_no
      case mine {
        True -> [run]
        False -> []
      }
    }),
  )
  list.flatten(found)
}

fn arguments() -> decode.Decoder(String) {
  use reason <- decode.field("reason", decode.string)
  decode.success(string.trim(reason))
}

type Failure {
  Claim(sessions.Refusal)
  Card(tasks.Refusal)
  NoCard
}

pub fn run(context: Context, call: Call, person: String) -> Response {
  case json.parse(call.arguments, arguments()) {
    Ok(reason) if reason != "" ->
      case declare(context, call, person, reason) {
        Ok(Nil) ->
          send_reply.done(
            "The card will be blocked with the first reason when this turn ends. Say now what you did.",
          )
        Error(Claim(refusal)) -> reply.refuse(refusal)
        Error(Card(refusal)) -> task_answer.refused(refusal)
        Error(NoCard) -> send_reply.done("Not kept: this turn does no card.")
      }
    Ok(_) | Error(_) -> send_reply.done("Not kept: give a reason.")
  }
}

fn declare(
  context: Context,
  call: Call,
  person: String,
  reason: String,
) -> Result(Nil, Failure) {
  let grant = call.grant
  use tx <- storage.transaction(context.database, fn(error) {
    Card(task_delivery.failed(error))
  })
  // As for a comment: Stop and a new claim do not pass between the two checks.
  use _ <- result.try(
    sessions.hold_claim(
      tx,
      grant.session_id,
      grant.turn_id,
      grant.claim_number,
      context.claim_seconds,
    )
    |> result.map_error(Claim),
  )
  use runs <- result.try(cards(tx, grant.turn_id) |> result.map_error(Card))
  use run <- result.try(
    list.find(runs, fn(run) {
      run.session_id == grant.session_id && run.starter == person
    })
    |> result.replace_error(NoCard),
  )
  task_endings.declare_blocked(
    tx,
    board: run.board,
    task: run.task,
    claim_no: run.claim_no,
    turn_id: grant.turn_id,
    reason: string.slice(reason, 0, longest),
  )
  |> result.map_error(Card)
  |> result.try(fn(saved) {
    case saved {
      True -> Ok(Nil)
      False -> Error(Card(tasks.StaleClaim))
    }
  })
}
