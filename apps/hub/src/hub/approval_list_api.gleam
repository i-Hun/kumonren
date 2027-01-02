//// The questions that wait for a person in the conversations of others.
//// Their own are on the cards of their conversations.

import approval_rules.{type Waiting, type WaitingCursor}
import approvals
import gleam/bool
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/approval_api
import hub/approval_target
import hub/context.{type Context}
import hub/named_approvers
import hub/reply
import hub/team_approvers
import people.{type Person}
import wisp.{type Request, type Response}

/// What waits for the caller: the call as it would be made, and for whom.
pub fn index(
  _request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  let found = collect(context, person, None, approval_rules.waiting_limit, [])
  case found {
    Ok(shown) -> reply.ok([#("approvals", json.preprocessed_array(shown))], 200)
    Error(refusal) -> reply.approvals_failed(refusal)
  }
}

fn collect(
  context: Context,
  person: Person,
  after: Option(WaitingCursor),
  slots: Int,
  collected: List(Json),
) -> Result(List(Json), approvals.Refusal) {
  use page <- result.try(
    approval_rules.waiting_page(context.database, person.id, after)
    |> result.map_error(named_approvers.refusal),
  )
  use #(slots, collected) <- result.try(
    list.try_fold(page.questions, #(slots, collected), fn(found, waiting) {
      let #(slots, collected) = found
      use <- bool.guard(slots == 0, Ok(found))
      use one <- result.map(shown(context, person, waiting))
      case one {
        Some(view) -> #(slots - 1, [view, ..collected])
        None -> found
      }
    }),
  )
  case slots, page.next {
    0, _ | _, None -> Ok(list.reverse(collected))
    _, Some(_) -> collect(context, person, page.next, slots, collected)
  }
}

/// Nothing for a question of their own conversation.
fn shown(
  context: Context,
  person: Person,
  waiting: Waiting,
) -> Result(Option(Json), approvals.Refusal) {
  use #(owner, session) <- result.try(approval_api.owner_of(
    context,
    waiting.turn_id,
  ))
  case owner == person.id {
    True -> Ok(None)
    False -> {
      use question <- result.try(
        approvals.find_question(context.database, waiting.request_id)
        |> result.try(option.to_result(_, approvals.UnknownRequest)),
      )
      let turn = team_approvers.Turn(session, waiting.turn_id)
      use visible <- result.try(team_approvers.visible(
        context.database,
        question,
        turn,
        person.id,
      ))
      use <- bool.guard(!visible, Ok(None))
      use earlier <- result.try(approval_api.earlier(context, question))
      use names <- result.map(
        named_approvers.names(context, [owner])
        |> result.replace_error(approvals.TryAgain),
      )
      Some(
        json.object([
          #("id", json.string(waiting.request_id)),
          #("tool", json.string(waiting.tool)),
          #("title", json.string(approval_api.title(question))),
          #("arguments", json.string(approval_target.shown(waiting.arguments))),
          #("action_digest", json.string(waiting.action_digest)),
          #("expires_at", json.string(waiting.expires_at)),
          #(
            "earlier_outcome_unknown",
            json.bool(earlier == approval_api.OutcomeUnknown),
          ),
          #("asked_for", json.string(string_of(names))),
        ]),
      )
    }
  }
}

fn string_of(names: List(String)) -> String {
  case names {
    [name, ..] -> name
    [] -> ""
  }
}

/// The answer of an eligible approver. To anybody else the question does not exist.
pub fn answer(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  case values {
    [id] ->
      case asked(context, person, id) {
        Error(refusal) -> reply.approvals_failed(refusal)
        Ok(None) -> reply.problem("unknown_approval", 404)
        Ok(Some(to)) -> approval_api.answer(request, context, to)
      }
    _ -> wisp.not_found()
  }
}

fn asked(
  context: Context,
  person: Person,
  id: String,
) -> Result(Option(approval_api.Answer), approvals.Refusal) {
  use approvers <- result.try(
    approval_rules.asked_of(context.database, id)
    |> result.map_error(named_approvers.refusal),
  )
  use question <- result.try(approvals.find_question(context.database, id))
  case list.contains(approvers, person.id), question {
    True, Some(question) -> {
      use #(_, session_id) <- result.try(approval_api.owner_of(
        context,
        question.turn_id,
      ))
      let turn = team_approvers.Turn(session_id, question.turn_id)
      use visible <- result.try(team_approvers.visible(
        context.database,
        question,
        turn,
        person.id,
      ))
      use <- bool.guard(!visible, Ok(None))
      Ok(Some(approval_api.Answer(person.id, session_id, question.turn_id, id)))
    }
    _, _ -> Ok(None)
  }
}
