//// What a request of an engine must prove before a route serves it.

import api_keys
import audit
import gleam/http/request
import gleam/list
import gleam/option
import gleam/result
import gleam/string
import hub/access
import hub/agent_chain
import hub/context.{type Context, Context}
import hub/key_session
import hub/paying_session
import hub/record
import hub/reply
import hub/shared_grant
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
  let refused = fn() { stranger_refused(context) }
  use grant <- proven(context, token, turn_id, refused)
  unshared(context, grant, next)
}

/// Like `require_turn`, for a token in the body. Only for a caller that has
/// already proved a working token of its own, so every refusal is recorded.
pub fn require_proof(
  context: Context,
  token: String,
  turn_id: String,
  next: fn(identity.Grant) -> Response,
) -> Response {
  let refused = fn() { caller_refused(context) }
  use grant <- proven(context, token, turn_id, refused)
  unshared(context, grant, next)
}

/// The turn of a shared thread is refused: a route that serves it says so.
fn unshared(
  context: Context,
  grant: identity.Grant,
  next: fn(identity.Grant) -> Response,
) -> Response {
  case grant.agent == shared_grant.agent {
    True -> {
      tool_refused(context, grant)
      reply.problem("tool_denied", 403)
    }
    False -> next(grant)
  }
}

/// `require_turn` for the routes that the turn of a shared thread needs to
/// think and to end. Every caller of this is on the allowlist.
pub fn require_turn_or_shared(
  request: Request,
  context: Context,
  turn_id: String,
  next: fn(identity.Grant) -> Response,
) -> Response {
  let token = reply.bearer(request) |> option.unwrap("")
  let refused = fn() { stranger_refused(context) }
  proven(context, token, turn_id, refused, next)
}

/// `require_running` on the same allowlist.
pub fn require_running_or_shared(
  request: Request,
  context: Context,
  turn_id: String,
  next: fn(identity.Grant) -> Response,
) -> Response {
  use grant <- require_turn_or_shared(request, context, turn_id)
  use _ <- require_claim(context, grant)
  next(grant)
}

fn proven(
  context: Context,
  token: String,
  turn_id: String,
  forged_or_expired: fn() -> Nil,
  next: fn(identity.Grant) -> Response,
) -> Response {
  case
    identity.verify_turn_token(
      context.turn_key,
      context.clock,
      token:,
      turn_id:,
    )
  {
    Ok(grant) -> next(grant)
    // A good token, so no stranger: each time counts.
    Error(identity.OtherTurn) -> {
      caller_refused(context)
      reply.problem("other_turn", 403)
    }
    Error(identity.Forged) | Error(identity.Expired) -> {
      forged_or_expired()
      reply.problem("unauthorized", 401)
    }
  }
}

/// Anybody can send such a token, see `record.refused`.
fn stranger_refused(context: Context) -> Nil {
  record.refused(context, "token.refused", "engine/turn")
}

fn caller_refused(context: Context) -> Nil {
  let entry =
    record.action(
      audit.Anonymous,
      option.None,
      "token.refused",
      "engine/turn",
      audit.Denied,
    )
  record.keep(context, entry)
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
  use allowed <- answer(context, grant, authority(context, grant))
  next(allowed.right)
}

fn answer(
  context: Context,
  grant: identity.Grant,
  checked: Result(agent_chain.Authority, agent_chain.Refusal),
  next: fn(agent_chain.Authority) -> Response,
) -> Response {
  case checked {
    Ok(allowed) -> next(allowed)
    Error(agent_chain.Unknown) -> reply.problem("try_again", 503)
    Error(agent_chain.Denied) -> stop(context, grant)
  }
}

/// The part of a split does not outlive the lead turn, or the deadline.
/// It ends like a turn that was stopped.
pub fn require_open_split(
  context: Context,
  grant: identity.Grant,
  next: fn() -> Response,
) -> Response {
  use _ <- require_person(context, grant)
  next()
}

pub fn authority(
  context: Context,
  grant: identity.Grant,
) -> Result(agent_chain.Authority, agent_chain.Refusal) {
  use standing <- result.try(agent_chain.owner(context, grant.session_id))
  chain(context, grant, standing)
}

fn chain(
  context: Context,
  grant: identity.Grant,
  standing: access.Standing,
) -> Result(agent_chain.Authority, agent_chain.Refusal) {
  agent_chain.check_standing(
    context,
    standing,
    grant.turn_id,
    grant.written_agent,
  )
}

/// `require_person` for a route that has just asked `access.standing` about the
/// conversation of the grant.
pub fn require_chain(
  context: Context,
  grant: identity.Grant,
  standing: access.Standing,
  next: fn(agent_chain.Authority) -> Response,
) -> Response {
  answer(context, grant, chain(context, grant, standing), next)
}

/// For callers that report a lost grant without trying to stop the turn.
pub fn split_is_open(
  context: Context,
  grant: identity.Grant,
) -> Result(Bool, split_guard.Unread) {
  case authority(context, grant) {
    Ok(_) -> Ok(True)
    Error(agent_chain.Denied) -> Ok(False)
    Error(agent_chain.Unknown) -> Error(split_guard.Unread)
  }
}

pub fn stop(context: Context, grant: identity.Grant) -> Response {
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

/// For what is the person's own: a program with a key opens none of it.
/// An executor has no key, so the conversation that pays is asked.
pub fn require_no_key(
  context: Context,
  grant: identity.Grant,
  next: fn() -> Response,
) -> Response {
  case paying_session.of(context.database, grant.session_id) {
    Error(_) -> reply.problem("try_again", 503)
    Ok(paying) ->
      case api_keys.payer(context.database, session_id: paying) {
        Error(trouble) -> {
          key_session.log(trouble)
          reply.problem("try_again", 503)
        }
        Ok(option.Some(_)) -> {
          tool_refused(context, grant)
          reply.problem("tool_denied", 403)
        }
        Ok(option.None) -> next()
      }
  }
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
