//// Answers that several routes share.

import approvals
import gleam/bit_array
import gleam/crypto
import gleam/http/request.{type Request as HttpRequest}
import gleam/json
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import mcp_hub
import models
import sessions
import wisp.{type Response}

/// A JSON object with these fields. The name says nothing about `status`.
pub fn ok(fields: List(#(String, json.Json)), status: Int) -> Response {
  json.object(fields)
  |> json.to_string
  |> wisp.json_response(status)
}

/// Whether this request did the work, or an earlier one with the same content.
pub type Effect {
  Applied
  Replayed
}

/// The field that tells it.
pub fn replayed(effect: Effect) -> #(String, json.Json) {
  #("replayed", json.bool(effect == Replayed))
}

/// The form of every error of the API: one field `error` with a fixed code.
pub fn problem(code: String, status: Int) -> Response {
  ok([#("error", json.string(code))], status)
}

/// The caller sees only a code; the detail goes to the log.
pub fn defect(detail: String) -> Response {
  wisp.log_error(detail)
  problem("internal", 500)
}

/// The token of the header `authorization`. Any other scheme is no token.
pub fn bearer(request: HttpRequest(body)) -> Option(String) {
  case request.get_header(request, "authorization") {
    Ok("Bearer " <> token) -> Some(token)
    _ -> None
  }
}

/// Compares in constant time.
pub fn has_token(request: HttpRequest(body), token: String) -> Bool {
  let given = bearer(request) |> option.unwrap("")
  crypto.secure_compare(
    bit_array.from_string(given),
    bit_array.from_string(token),
  )
}

/// Whether the request proves to be of an engine. Compares in constant time.
pub fn has_engine_proof(request: HttpRequest(body), token: String) -> Bool {
  request.get_header(request, "x-kumonren-engine-token")
  |> result.unwrap("")
  |> bit_array.from_string
  |> crypto.secure_compare(bit_array.from_string(token))
}

/// The status and the code for a refusal of `sessions`. Details of a defect go
/// to the log only.
pub fn refuse(refusal: sessions.Refusal) -> Response {
  case refusal {
    sessions.ModelNotSelected -> problem("model_not_selected", 409)
    sessions.OtherModel -> problem("other_model", 412)
    sessions.OtherAgent -> problem("other_agent", 409)
    sessions.ModelUnavailable -> problem("model_unavailable", 409)
    sessions.AgentQuarantined -> problem("agent_quarantined", 409)
    sessions.SharedConversation -> problem("not_allowed", 409)
    sessions.InvalidSessionId -> problem("invalid_session_id", 422)
    sessions.InvalidRequestKey | sessions.InvalidClaimKey ->
      problem("invalid_idempotency_key", 422)
    sessions.EmptyText -> problem("empty_text", 422)
    sessions.EmptyAnswer -> problem("empty_answer", 422)
    sessions.InvalidCode -> problem("invalid_code", 422)
    sessions.InvalidSandboxName -> problem("invalid_sandbox_name", 422)
    sessions.NullCharacter -> problem("null_character", 422)
    sessions.TextTooLong(..) -> problem("text_too_long", 422)
    sessions.RequestKeyReused -> problem("idempotency_key_reused", 409)
    sessions.TryAgain -> problem("try_again", 503)
    sessions.StoreDefect(detail:) -> defect("sessions: " <> detail)
    sessions.UnknownSession -> problem("unknown_session", 404)
    sessions.TurnFinished | sessions.ClaimFinished ->
      problem("turn_finished", 409)
    sessions.ClaimLost -> problem("claim_lost", 409)
    sessions.TurnStopped -> problem("turn_stopped", 409)
    sessions.StopNotRequested -> problem("stop_not_requested", 409)
    sessions.InvalidTurnId -> problem("invalid_turn_id", 422)
    sessions.UnknownTurn -> problem("unknown_turn", 404)
    // The hub makes these values itself, so a refusal of them is its defect.
    sessions.InvalidSequence
    | sessions.InvalidClaimNumber
    | sessions.InvalidLease
    | sessions.TurnIdReused
    | sessions.UnknownMessage
    | sessions.NotClaimed -> problem("turn_refused", 409)
  }
}

/// The hub asked for itself, so any refusal but a lost answer is its defect.
pub fn approvals_failed(refusal: approvals.Refusal) -> Response {
  case refusal {
    approvals.TryAgain -> problem("try_again", 503)
    approvals.Invalid(_)
    | approvals.DeniedByMode
    | approvals.RequestIdReused
    | approvals.UnknownRequest
    | approvals.NotAnApprover
    | approvals.ApprovalStale
    | approvals.Cancelled
    | approvals.AlreadyUsed
    | approvals.AlreadyDecided
    | approvals.Expired
    | approvals.Denied
    | approvals.NotDecided
    | approvals.Failed(_) -> defect("approvals: " <> string.inspect(refusal))
  }
}

/// The status and the code for a refusal about documents.
pub fn refused_document(refusal: mcp_hub.Refusal) -> Response {
  case refusal {
    mcp_hub.ToolDenied -> problem("tool_denied", 403)
    mcp_hub.UnknownDocument -> problem("unknown_document", 404)
    mcp_hub.InvalidCitation(..) -> problem("invalid_citation", 422)
    mcp_hub.TryAgain -> problem("try_again", 503)
    mcp_hub.Failed(detail:) -> defect("documents: " <> detail)
    mcp_hub.InvalidTurnId
    | mcp_hub.InvalidName
    | mcp_hub.InvalidReport
    | mcp_hub.NameTaken -> defect("documents: unexpected refusal")
  }
}

/// The field of a model answer that says what it cost.
pub fn billed(billing: models.Billing) -> #(String, json.Json) {
  case billing {
    models.Charged(cost_micro:) -> #("charged_micro", json.int(cost_micro))
    models.Held(maximum_micro:, reason:) -> {
      case reason {
        models.NoUsage -> wisp.log_warning("model call without token counts")
        models.NotRecorded(detail:) ->
          wisp.log_error("settlement not recorded: " <> detail)
      }
      #("held_micro", json.int(maximum_micro))
    }
  }
}
