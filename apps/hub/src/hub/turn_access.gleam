//// What a request of an engine must prove before a route serves it.

import audit
import gleam/http/request
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/access
import hub/context.{type Context, Context}
import hub/record
import hub/reply
import hub/split_guard
import identity
import rights.{type SessionRight}
import sessions
import wisp.{type Request, type Response}

const key_limit = 64

const key_characters =
  "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_"

/// Checks the token of the request against the turn in the path. Whether the
/// engine still holds the turn is not asked here.
pub fn require_turn(
  request: Request,
  context: Context,
  turn_id: String,
  next: fn(identity.Grant) -> Response,
) -> Response {
  let token = reply.bearer(request) |> option.unwrap("")
  require_proof(context, token, turn_id, next)
}

/// Like `require_turn`, for a token that did not come in the header.
pub fn require_proof(
  context: Context,
  token: String,
  turn_id: String,
  next: fn(identity.Grant) -> Response,
) -> Response {
  let refuse = fn(code, status) {
    record.refused(context, "token.refused", "engine/turn")
    reply.problem(code, status)
  }
  case
    identity.verify_turn_token(
      context.turn_key,
      context.clock,
      token:,
      turn_id:,
    )
  {
    Ok(grant) -> next(grant)
    Error(identity.OtherTurn) -> refuse("other_turn", 403)
    Error(identity.Forged) | Error(identity.Expired) ->
      refuse("unauthorized", 401)
  }
}

/// Which turn and claim a token was given for, also after its time. It proves no
/// right, so the caller must prove itself in another way.
pub fn require_past_proof(
  context: Context,
  token: String,
  turn_id: String,
  next: fn(identity.Grant) -> Response,
) -> Response {
  let context = Context(..context, clock: identity.clock(fn() { 0 }))
  require_proof(context, token, turn_id, next)
}

/// The token proves a signed right; whether the engine still holds the turn is
/// in the database. Call it after the body is read: a slow body can outlive both.
pub fn require_running(
  request: Request,
  context: Context,
  turn_id: String,
  next: fn(identity.Grant) -> Response,
) -> Response {
  use grant <- require_turn(request, context, turn_id)
  use _ <- require_claim(context, grant)
  next(grant)
}

/// Checks the claim and extends its lease: an engine at work is not silent.
/// `next` gets the right that was asked, so no route asks again.
pub fn require_claim(
  context: Context,
  grant: identity.Grant,
  next: fn(SessionRight) -> Response,
) -> Response {
  use right <- require_person(context, grant)
  case
    sessions.renew_claim(
      context.turns,
      turn_id: grant.turn_id,
      claim_number: grant.claim_number,
      lease_seconds: context.claim_seconds,
    )
  {
    Ok(Nil) -> next(right)
    Error(refusal) -> reply.refuse(refusal)
  }
}

/// A turn does not outlive the right of its person. It ends like one that they
/// stopped, so the engine needs to know nothing about people.
pub fn require_person(
  context: Context,
  grant: identity.Grant,
  next: fn(SessionRight) -> Response,
) -> Response {
  case access.may_work(context, grant.session_id) {
    Ok(right) -> require_open_split(context, grant, fn() { next(right) })
    Error(access.Unknown) -> reply.problem("try_again", 503)
    Error(access.NotActive) | Error(access.KeyEnded) -> stop(context, grant)
  }
}

/// The part of a split does not outlive the lead turn, or the deadline
/// (ADR-0080). It ends like a turn that was stopped.
pub fn require_open_split(
  context: Context,
  grant: identity.Grant,
  next: fn() -> Response,
) -> Response {
  case split_is_open(context, grant) {
    Ok(True) -> next()
    Ok(False) -> stop(context, grant)
    Error(split_guard.Unread) -> reply.problem("try_again", 503)
  }
}

/// True for a turn that is no part.
fn split_is_open(
  context: Context,
  grant: identity.Grant,
) -> Result(Bool, split_guard.Unread) {
  let identity.Grant(session_id:, turn_id:, ..) = grant
  use split <- result.try(split_guard.part_of(context, session_id, turn_id))
  case split {
    None -> Ok(True)
    Some(split) -> split_guard.may_work(context, split)
  }
}

fn stop(context: Context, grant: identity.Grant) -> Response {
  let identity.Grant(session_id:, turn_id:, ..) = grant
  case sessions.stop_turn(context.turns, session_id:, turn_id:) {
    Ok(_) -> reply.refuse(sessions.TurnStopped)
    Error(refusal) -> reply.refuse(refusal)
  }
}

/// Whether a refused request may be sent again: not after Stop, a lost claim or
/// a right that is gone or unknown.
/// A lease is never shortened, so one second only asks. More would let a hub
/// that repeats keep the turn of a dead engine.
pub fn still_holds(context: Context, grant: identity.Grant) -> Bool {
  sessions.renew_claim(
    context.turns,
    turn_id: grant.turn_id,
    claim_number: grant.claim_number,
    lease_seconds: 1,
  )
  == Ok(Nil)
  && result.is_ok(access.may_work(context, grant.session_id))
  && split_is_open(context, grant) == Ok(True)
}

/// The engine asked for a tool that this turn does not have. The name it gave
/// is its text and is not kept.
pub fn tool_refused(context: Context, grant: identity.Grant) -> Nil {
  let owner = option.from_result(access.owner(context, grant.session_id))
  record.keep(
    context,
    record.action(
      audit.Engine,
      owner,
      "tool.refused",
      "turn/" <> grant.turn_id,
      audit.Denied,
    ),
  )
}

/// The key makes a repeat of the request known: 1 to 64 letters, digits, `-`
/// and `_`.
pub fn require_key(request: Request, next: fn(String) -> Response) -> Response {
  let key = request.get_header(request, "idempotency-key") |> result.unwrap("")
  case is_key(key) {
    True -> next(key)
    False -> reply.problem("invalid_idempotency_key", 422)
  }
}

/// The rule of `sessions` for the ids that a caller chooses.
pub fn is_key(text: String) -> Bool {
  let characters = string.to_graphemes(text)
  let length = list.length(characters)
  length > 0
  && length <= key_limit
  && list.all(characters, string.contains(key_characters, _))
}
