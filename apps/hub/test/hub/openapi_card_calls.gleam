//// The calls of the card of a waiting turn: success and each error.

import approvals
import gleam/erlang/process
import gleam/http.{Get}
import gleam/json
import gleam/option.{None, Some}
import gleam/string
import hub/api_session_support as browser
import hub/context.{type Context, Context}
import hub/keyed_get
import hub/keyed_prepared
import hub/keyed_private
import hub/openapi.{type Operation}
import hub/openapi_broken as broken
import hub/openapi_calls
import hub/support.{type Turn}
import mcp_hub
import people
import rights
import sessions
import storage
import wisp.{type Request}
import wisp/simulate

/// The conversations of one agent, as the calls of a card see them.
pub type Agent {
  Agent(
    context: Context,
    /// The path up to the name of a conversation.
    root: String,
    /// A new conversation with a claimed turn.
    claimed: fn() -> #(String, Turn),
    /// The hub in which the check of the right fails so.
    broken: fn(rights.Refusal) -> Context,
  )
}

/// A running turn with a question for these people.
fn question(
  agent: Agent,
  approvers: List(String),
  seconds: Int,
) -> #(String, Turn, String, String) {
  let #(session, turn) = agent.claimed()
  let id = support.fresh("card")
  let assert Ok(approvals.Waiting(digest)) =
    approvals.request(
      approvals.postgres(agent.context.database),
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

fn card_path(
  agent: Agent,
  session: String,
  turn_id: String,
  id: String,
) -> String {
  agent.root <> session <> "/turns/" <> turn_id <> "/approvals/" <> id
}

fn decision(path: String, decision: String, digest: String) -> Request {
  openapi_calls.post(path, "a", [
    #("decision", json.string(decision)),
    #("action_digest", json.string(digest)),
  ])
}

pub fn answer_card(of: Operation) -> Nil {
  use agent <- personal_card
  card_calls(of, agent)
}

pub fn review_card(of: Operation) -> Nil {
  use agent <- personal_card
  review_calls(of, agent)
}

fn personal_card(run: fn(Agent) -> Nil) -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let claimed = fn() {
    let session = support.fresh("s")
    #(session, support.claimed(context, session))
  }
  let broken = broken.owner_fails(context, _)
  run(Agent(context, "/api/v1/sessions/", claimed, broken))
}

pub fn review_calls(of: Operation, agent: Agent) -> Nil {
  let assert Ok(vault) = mcp_hub.vault(string.repeat("v", 32))
  let context = Context(..agent.context, review_vault: Some(vault))
  let #(session, turn) = agent.claimed()
  let id = support.fresh("card")
  let owner = people.local_user.id
  let text = "{ \"value\": \"synthetic\" }\n"
  let assert Ok(payload) = keyed_private.prepare(context, text)
  let assert Ok(_) =
    storage.transaction(
      context.database,
      fn(_) { keyed_get.Unavailable },
      fn(tx) {
        let assert Ok(approvals.Waiting(digest)) =
          approvals.request(
            approvals.requesting(tx),
            mode: approvals.AlwaysAsk,
            request_id: id,
            turn_id: turn.id,
            tool: keyed_prepared.tool,
            arguments: "@route:keyed-json:fixture\n{}",
            approvers: [owner],
            ttl_seconds: 600,
          )
        keyed_private.keep(tx, id, digest, owner, payload)
      },
    )
  let person = browser.sign_in(context)
  let path = card_path(agent, session, turn.id, id)
  let get = browser.ask(person, Get, path)
  let ok = openapi_calls.expect(context, of, 200, get)
  assert support.text_of(ok.1, "body") == text
  openapi_calls.covered(of, [
    ok,
    openapi_calls.expect(context, of, 401, simulate.request(Get, path)),
    openapi_calls.expect(context, of, 403, openapi_calls.get(path)),
    openapi_calls.expect(
      context,
      of,
      404,
      browser.ask(person, Get, path <> "-absent"),
    ),
    openapi_calls.expect(
      context,
      of,
      422,
      browser.ask(person, Get, card_path(agent, "a.b", turn.id, id)),
    ),
    openapi_calls.expect(agent.broken(rights.Failed("synthetic")), of, 500, get),
    openapi_calls.expect(Context(..context, review_vault: None), of, 503, get),
  ])
}

pub fn card_calls(of: Operation, agent: Agent) -> Nil {
  let context = agent.context
  let local = [people.local_user.id]
  let #(session, turn, id, digest) = question(agent, local, 600)
  let path = card_path(agent, session, turn.id, id)
  let approve = decision(path, "approve", digest)
  let try = fn(context, status, request) {
    openapi_calls.expect(context, of, status, request)
  }
  let stale = try(context, 409, decision(path, "approve", "sha256:00"))
  let approved = try(context, 200, approve)
  let #(other, other_turn, other_id, other_digest) =
    question(agent, ["somebody-else"], 600)
  let #(late, late_turn, late_id, late_digest) = question(agent, local, 1)
  let late_request =
    decision(card_path(agent, late, late_turn.id, late_id), "deny", late_digest)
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
  openapi_calls.covered(of, [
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
        card_path(agent, other, other_turn.id, other_id),
        "approve",
        other_digest,
      ),
    ),
    try(context, 401, openapi_calls.without_token(approve)),
    try(
      context,
      404,
      decision(card_path(agent, other, turn.id, id), "deny", digest),
    ),
    try(
      context,
      404,
      decision(
        card_path(agent, support.fresh("s"), turn.id, id),
        "deny",
        digest,
      ),
    ),
    try(
      context,
      404,
      decision(card_path(agent, session, turn.id, "none"), "deny", digest),
    ),
    try(context, 400, openapi_calls.raw(openapi_calls.post(path, "a", []), "{")),
    try(context, 413, decision(path, "approve", string.repeat("a", 200_000))),
    try(context, 415, simulate.string_body(approve, "approve")),
    // Without each required field of the schema.
    try(
      context,
      422,
      openapi_calls.post(path, "a", [#("decision", json.string("approve"))]),
    ),
    try(
      context,
      422,
      openapi_calls.post(path, "a", [#("action_digest", json.string("x"))]),
    ),
    try(context, 422, decision(path, "maybe", digest)),
    try(
      context,
      422,
      decision(card_path(agent, "a.b", turn.id, id), "deny", digest),
    ),
    try(agent.broken(rights.Failed("synthetic")), 500, approve),
    try(agent.broken(rights.TryAgain), 503, approve),
  ])
}
