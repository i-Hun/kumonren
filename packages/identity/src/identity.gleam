//// Public entry of the identity module. Other packages import only this file.
////
//// A turn token is a JWT signed with Ed25519. It grants one engine the right of
//// one turn for a few minutes; it is not a session cookie. Whoever has the
//// public keys can check it, and only the hub can sign it.
//// The key of a sandbox opens that sandbox at the launcher.

import gleam/bool
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import identity/domain
import identity/issue_turn_token/handler as issue
import identity/jwt
import identity/payload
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
    /// The agent that people wrote and that answers in this turn, as
    /// `scope/name:version`; none for the agents that everybody has.
    written_agent: Option(String),
  )
}

/// What a gateway requires of each token.
pub const issuer = payload.issuer

/// What a gateway requires in the field `aud`.
pub const audience = payload.audience

/// The time as Unix seconds. Built by `clock`.
pub type Clock =
  ports.Clock

/// Why a secret gives no key.
pub type KeyRefusal {
  KeyTooShort
  /// `crypto` gave no pair for the secret.
  NoKeyPair
}

/// The key pair that signs turn tokens, and one more that is only accepted
/// while keys change. They never appear in an error.
pub opaque type SigningKey {
  SigningKey(current: jwt.Key, other: Option(jwt.Key))
}

/// Why there is no token. `InvalidGrant` names the field, not its value.
pub type IssueRefusal {
  InvalidGrant(field: String)
  InvalidLifetime
  NotSigned
}

/// Why a token gives no right. `Forged` is any token that our keys did not sign
/// as it is.
pub type TokenRefusal {
  Forged
  Expired
  OtherTurn
}

const secret_bytes = 32

/// A secret of at least 32 bytes gives the key pair. There is no default.
pub fn signing_key(secret: String) -> Result(SigningKey, KeyRefusal) {
  key_pair(secret) |> result.map(SigningKey(_, other: None))
}

/// Tokens of the other secret are accepted too, and its public key is listed.
/// So a new key is known everywhere before it signs, and an old one until its
/// last token expires.
pub fn accept_other(
  key: SigningKey,
  secret: String,
) -> Result(SigningKey, KeyRefusal) {
  key_pair(secret)
  |> result.map(fn(other) { SigningKey(..key, other: Some(other)) })
}

fn key_pair(secret: String) -> Result(jwt.Key, KeyRefusal) {
  use <- bool.guard(
    string.code_unit_size(secret) < secret_bytes,
    Error(KeyTooShort),
  )
  jwt.key(secret) |> result.replace_error(NoKeyPair)
}

/// The JSON Web Key Set with which a gateway checks turn tokens.
pub fn public_keys(key: SigningKey) -> String {
  json.object([#("keys", json.array(key_list(key), jwt.public))])
  |> json.to_string
}

fn key_list(key: SigningKey) -> List(jwt.Key) {
  case key.other {
    Some(other) -> [key.current, other]
    None -> [key.current]
  }
}

/// Unix seconds. The application passes the real clock.
pub fn clock(now now: fn() -> Int) -> Clock {
  ports.Clock(now:)
}

/// Whoever has the token has the right, until it expires. The lifetime is 1 to
/// 900 seconds.
pub fn issue_turn_token(
  key: SigningKey,
  clock: Clock,
  grant grant: Grant,
  lifetime_seconds lifetime_seconds: Int,
) -> Result(String, IssueRefusal) {
  issue.handle(
    key.current,
    clock.now(),
    issue.Command(grant: grant_to_domain(grant), lifetime_seconds:),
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
  verify.handle(key_list(key), clock.now(), token, turn_id)
  |> result.map(domain_grant_to_public)
  |> result.map_error(token_refusal)
}

/// The same proof where a request names no turn: the grant says which one it is.
pub fn read_turn_token(
  key: SigningKey,
  clock: Clock,
  token token: String,
) -> Result(Grant, TokenRefusal) {
  verify.read(key_list(key), clock.now(), token)
  |> result.map(domain_grant_to_public)
  |> result.map_error(token_refusal)
}

/// The names have to be equal, without patterns.
pub fn allows_model(grant: Grant, model: String) -> Bool {
  grant.model == model
}

/// The names have to be equal, without patterns.
pub fn allows_tool(grant: Grant, tool: String) -> Bool {
  list.contains(grant.tools, tool)
}

/// Opens one sandbox of the launcher and no other. `secret` is the token of the
/// launcher, which the key does not reveal.
pub fn sandbox_key(secret secret: String, name name: String) -> String {
  sandbox_key.handle(secret, name)
}

fn grant_to_domain(grant: Grant) -> domain.Grant {
  domain.Grant(
    turn_id: grant.turn_id,
    session_id: grant.session_id,
    claim_number: grant.claim_number,
    agent: grant.agent,
    model: grant.model,
    tools: grant.tools,
    written_agent: grant.written_agent,
  )
}

fn domain_grant_to_public(grant: domain.Grant) -> Grant {
  Grant(
    turn_id: grant.turn_id,
    session_id: grant.session_id,
    claim_number: grant.claim_number,
    agent: grant.agent,
    model: grant.model,
    tools: grant.tools,
    written_agent: grant.written_agent,
  )
}

fn issue_refusal(refusal: issue.Refusal) -> IssueRefusal {
  case refusal {
    issue.InvalidGrant(field:) -> InvalidGrant(field)
    issue.InvalidLifetime -> InvalidLifetime
    issue.NotSigned -> NotSigned
  }
}

fn token_refusal(refusal: verify.Refusal) -> TokenRefusal {
  case refusal {
    verify.Forged -> Forged
    verify.Expired -> Expired
    verify.OtherTurn -> OtherTurn
  }
}
