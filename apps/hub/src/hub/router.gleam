//// HTTP surface of the hub. It translates; it decides nothing.

import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/dynamic/decode
import gleam/http
import gleam/http/request
import gleam/json
import gleam/result
import sessions
import wisp.{type Request, type Response}

/// The use case behind the route: session id, request key and text.
pub type AcceptMessage =
  fn(String, String, String) -> Result(sessions.Receipt, sessions.Refusal)

pub type Context {
  Context(accept_message: AcceptMessage, access_token: String)
}

const body_limit = 200_000

pub fn handle(request: Request, context: Context) -> Response {
  use <- wisp.log_request(request)
  use <- wisp.rescue_crashes
  let request = wisp.set_max_body_size(request, body_limit)
  case wisp.path_segments(request) {
    ["healthz"] -> wisp.ok()
    ["api", "v1", "sessions", session_id, "messages"] -> {
      use <- require_token(request, context.access_token)
      use <- wisp.require_method(request, http.Post)
      accept_message(request, context, session_id)
    }
    _ -> wisp.not_found()
  }
}

fn require_token(
  request: Request,
  token: String,
  next: fn() -> Response,
) -> Response {
  let given = request.get_header(request, "authorization") |> result.unwrap("")
  let matches =
    crypto.secure_compare(
      bit_array.from_string(given),
      bit_array.from_string("Bearer " <> token),
    )
  use <- bool.lazy_guard(!matches, fn() { problem("unauthorized", 401) })
  next()
}

fn accept_message(
  request: Request,
  context: Context,
  session_id: String,
) -> Response {
  let request_key =
    request.get_header(request, "idempotency-key") |> result.unwrap("")
  use body <- wisp.require_json(request)
  case decode.run(body, decode.at(["text"], decode.string)) {
    Error(_) -> problem("invalid_body", 422)
    Ok(text) ->
      case context.accept_message(session_id, request_key, text) {
        Ok(sessions.Accepted(sequence:)) -> receipt(sequence, False)
        Ok(sessions.Replayed(sequence:)) -> receipt(sequence, True)
        Error(refusal) -> refuse(refusal)
      }
  }
}

fn receipt(sequence: Int, replayed: Bool) -> Response {
  json.object([
    #("sequence", json.int(sequence)),
    #("replayed", json.bool(replayed)),
  ])
  |> json.to_string
  |> wisp.json_response(202)
}

fn refuse(refusal: sessions.Refusal) -> Response {
  case refusal {
    sessions.InvalidSessionId -> problem("invalid_session_id", 422)
    sessions.InvalidRequestKey -> problem("invalid_idempotency_key", 422)
    sessions.EmptyText -> problem("empty_text", 422)
    sessions.NullCharacter -> problem("null_character", 422)
    sessions.TextTooLong(..) -> problem("text_too_long", 422)
    sessions.RequestKeyReused -> problem("idempotency_key_reused", 409)
    sessions.TryAgain -> problem("try_again", 503)
    sessions.StoreDefect(detail:) -> {
      wisp.log_error("accept_message: " <> detail)
      problem("internal", 500)
    }
    // The turn refusals never come from accept_message, but the list is one.
    sessions.InvalidTurnId
    | sessions.InvalidClaimKey
    | sessions.InvalidCode
    | sessions.InvalidSequence
    | sessions.EmptyAnswer -> problem("invalid_request", 422)
    sessions.TurnIdReused
    | sessions.UnknownMessage
    | sessions.UnknownTurn
    | sessions.UnknownSession
    | sessions.NotClaimed
    | sessions.TurnFinished
    | sessions.ClaimFinished -> problem("turn_refused", 409)
  }
}

fn problem(code: String, status: Int) -> Response {
  json.object([#("error", json.string(code))])
  |> json.to_string
  |> wisp.json_response(status)
}
