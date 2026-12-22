//// Public entry of the identity module. Other packages import only this file.
////
//// A turn token is a JSON payload signed with HMAC-SHA256. It grants one
//// engine the right of one turn for a few minutes; it is not a session cookie.
//// The key of a sandbox opens that sandbox at the launcher.

import gleam/list
import gleam/result
import identity/domain
import identity/issue_turn_token/handler as issue
import identity/ports
import identity/sandbox_key
import identity/verify_turn_token/handler as verify

/// The whole right of one engine for one turn.
pub type Grant {
  Grant(
    turn_id: String,
    session_id: String,
    /// Which claim of the turn holds this token.
    claim_number: Int,
    agent: String,
    model: String,
    tools: List(String),
  )
}

pub type Clock =
  ports.Clock

pub type KeyRefusal {
  KeyTooShort
}

/// A key that signs turn tokens. It never appears in an error.
pub opaque type SigningKey {
  SigningKey(inner: domain.Key)
}

pub type IssueRefusal {
  InvalidGrant(field: String)
  InvalidLifetime
}

pub type TokenRefusal {
  Forged
  Expired
  OtherTurn
}

/// A secret of at least 32 bytes. There is no default key.
pub fn signing_key(secret: String) -> Result(SigningKey, KeyRefusal) {
  case domain.signing_key(secret) {
    Ok(inner) -> Ok(SigningKey(inner))
    Error(domain.KeyTooShort) -> Error(KeyTooShort)
  }
}

/// Unix seconds. The application passes the real clock.
pub fn clock(now now: fn() -> Int) -> Clock {
  ports.Clock(now:)
}

pub fn issue_turn_token(
  key: SigningKey,
  clock: Clock,
  grant grant: Grant,
  lifetime_seconds lifetime_seconds: Int,
) -> Result(String, IssueRefusal) {
  let SigningKey(inner) = key
  issue.handle(
    inner,
    clock.now(),
    issue.Command(grant: to_domain(grant), lifetime_seconds:),
  )
  |> result.map_error(issue_refusal)
}

/// The turn id is the turn this request is about; the token must name the same
/// turn. Signature, payload, expiry and turn are checked in that order.
///
/// This proves the signed right of the token only. The hub still checks in its
/// database that the turn is running and that this claim still holds it.
pub fn verify_turn_token(
  key: SigningKey,
  clock: Clock,
  token token: String,
  turn_id turn_id: String,
) -> Result(Grant, TokenRefusal) {
  let SigningKey(inner) = key
  verify.handle(inner, clock.now(), token, turn_id)
  |> result.map(to_public)
  |> result.map_error(token_refusal)
}

pub fn allows_model(grant: Grant, model: String) -> Bool {
  grant.model == model
}

pub fn allows_tool(grant: Grant, tool: String) -> Bool {
  list.contains(grant.tools, tool)
}

/// Opens one sandbox of the launcher and no other. `secret` is the token of the
/// launcher, which the key does not reveal.
pub fn sandbox_key(secret secret: String, name name: String) -> String {
  sandbox_key.handle(secret, name)
}

fn to_domain(grant: Grant) -> domain.Grant {
  domain.Grant(
    turn_id: grant.turn_id,
    session_id: grant.session_id,
    claim_number: grant.claim_number,
    agent: grant.agent,
    model: grant.model,
    tools: grant.tools,
  )
}

fn to_public(grant: domain.Grant) -> Grant {
  Grant(
    turn_id: grant.turn_id,
    session_id: grant.session_id,
    claim_number: grant.claim_number,
    agent: grant.agent,
    model: grant.model,
    tools: grant.tools,
  )
}

fn issue_refusal(refusal: issue.Refusal) -> IssueRefusal {
  case refusal {
    issue.InvalidGrant(field:) -> InvalidGrant(field)
    issue.InvalidLifetime -> InvalidLifetime
  }
}

fn token_refusal(refusal: verify.Refusal) -> TokenRefusal {
  case refusal {
    verify.Forged -> Forged
    verify.Expired -> Expired
    verify.OtherTurn -> OtherTurn
  }
}
