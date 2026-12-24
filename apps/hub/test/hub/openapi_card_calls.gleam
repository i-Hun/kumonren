//// The calls of the card of a waiting turn: success and each error.

import approvals
import gleam/erlang/process
import gleam/json
import gleam/option.{None}
import gleam/string
import hub/context.{type Context}
import hub/openapi.{type Operation}
import hub/openapi_broken as broken
import hub/openapi_calls.{covered, expect, post, raw, without_token}
import hub/support.{type Turn}
import people
import rights
import sessions
import wisp.{type Request}
import wisp/simulate

/// A running turn with a question for these people.
fn question(
  context: Context,
  approvers: List(String),
  seconds: Int,
) -> #(String, Turn, String, String) {
  let session = support.fresh("s")
  let turn = support.claimed(context, session)
  let id = support.fresh("card")
  let assert Ok(approvals.Waiting(digest)) =
    approvals.request(
      approvals.postgres(context.db),
      mode: approvals.AlwaysAsk,
      request_id: id,
      turn_id: turn.id,
      tool: "send",
      arguments: "{}",
      approvers:,
      ttl_seconds: seconds,
    )
  #(session, turn, id, digest)
}

fn card_path(session: String, turn_id: String, id: String) -> String {
  "/api/v1/sessions/" <> session <> "/turns/" <> turn_id <> "/approvals/" <> id
}

fn decision(path: String, decision: String, digest: String) -> Request {
  post(path, "a", [
    #("decision", json.string(decision)),
    #("action_digest", json.string(digest)),
  ])
}

pub fn answer_card(of: Operation) {
  use db <- support.with_database
  let context = support.hub(db, None)
  let local = [people.local_user.id]
  let #(session, turn, id, digest) = question(context, local, 600)
  let path = card_path(session, turn.id, id)
  let approve = decision(path, "approve", digest)
  let try = fn(context, status, request) {
    expect(context, of, status, request)
  }
  let stale = try(context, 409, decision(path, "approve", "sha256:00"))
  let approved = try(context, 200, approve)
  let #(other, other_turn, other_id, other_digest) =
    question(context, ["somebody-else"], 600)
  let #(late, late_turn, late_id, late_digest) = question(context, local, 1)
  let late_request =
    decision(card_path(late, late_turn.id, late_id), "deny", late_digest)
  process.sleep(1200)
  let expired = try(context, 409, late_request)
  assert string.contains(expired.1, "approval_expired")
  let assert Ok(_) =
    sessions.fail_turn(
      context.turns,
      turn_id: late_turn.id,
      claim_number: 1,
      code: "broken",
    )
  covered(of, [
    stale,
    approved,
    expired,
    try(context, 200, approve),
    try(context, 409, decision(path, "deny", digest)),
    try(context, 409, late_request),
    try(
      context,
      403,
      decision(
        card_path(other, other_turn.id, other_id),
        "approve",
        other_digest,
      ),
    ),
    try(context, 401, without_token(approve)),
    try(context, 404, decision(card_path(other, turn.id, id), "deny", digest)),
    try(
      context,
      404,
      decision(card_path(support.fresh("s"), turn.id, id), "deny", digest),
    ),
    try(
      context,
      404,
      decision(card_path(session, turn.id, "none"), "deny", digest),
    ),
    try(context, 400, raw(post(path, "a", []), "{")),
    try(context, 413, decision(path, "approve", string.repeat("a", 200_000))),
    try(context, 415, simulate.string_body(approve, "approve")),
    // Without each required field of the schema.
    try(context, 422, post(path, "a", [#("decision", json.string("approve"))])),
    try(context, 422, post(path, "a", [#("action_digest", json.string("x"))])),
    try(context, 422, decision(path, "maybe", digest)),
    try(context, 422, decision(card_path("a.b", turn.id, id), "deny", digest)),
    try(broken.owner_fails(context, rights.Failed("synthetic")), 500, approve),
    try(broken.owner_fails(context, rights.TryAgain), 503, approve),
  ])
}
