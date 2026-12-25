//// Only the name kept by the session can select provider settings. Resolve it
//// afresh on each hub: a token can outlive a change of the catalogue.

import gleam/list
import gleam/option.{type Option, None, Some}
import hub/context.{type Context, Context}
import hub/reply
import identity
import sessions
import wisp.{type Response}

/// Pending turns from before model selection first bind the operator's model.
/// Never replace an existing name, even if it has left the catalogue.
pub fn at_claim(
  context: Context,
  session_id: String,
  unavailable: fn(String) -> Response,
  next: fn(Context) -> Response,
) -> Response {
  case sessions.bind_model(context.db, session_id:, model: context.model) {
    Error(refusal) -> reply.refuse(refusal)
    Ok(name) ->
      case scoped(context, name) {
        Some(selected) -> next(selected)
        None -> unavailable("model_unavailable")
      }
  }
}

/// The signed grant must still agree with the conversation. No engine input
/// participates in the lookup, including for summaries and image uploads.
pub fn require(
  context: Context,
  grant: identity.Grant,
  next: fn(Context) -> Response,
) -> Response {
  case sessions.session_model(context.db, session_id: grant.session_id) {
    Error(refusal) -> reply.refuse(refusal)
    Ok(Some(name)) if name == grant.model ->
      case scoped(context, name) {
        Some(selected) -> next(selected)
        None -> fail(context, grant)
      }
    Ok(Some(_)) | Ok(None) -> reply.problem("model_not_allowed", 403)
  }
}

fn fail(context: Context, grant: identity.Grant) -> Response {
  case
    sessions.fail_turn(
      context.turns,
      turn_id: grant.turn_id,
      claim_number: grant.claim_number,
      code: "model_unavailable",
    )
  {
    Ok(_) -> reply.refuse(sessions.ModelUnavailable)
    Error(refusal) -> reply.refuse(refusal)
  }
}

fn scoped(context: Context, name: String) -> Option(Context) {
  case name == context.model {
    True -> Some(context)
    False -> {
      use model <- option.map(
        list.find(context.additional_models, fn(model) { model.model == name })
        |> option.from_result,
      )
      Context(
        ..context,
        model: name,
        model_profile: model.model_profile,
        route: model.route,
        provider: option.map(context.provider, fn(_) { model.provider }),
        input_tokens: model.input_tokens,
        retry: model.retry,
        turn_limit_micro: model.turn_limit_micro,
        turn_request_limit: model.turn_request_limit,
      )
    }
  }
}
