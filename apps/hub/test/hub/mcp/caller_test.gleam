//// Who a turn token stands for when the gateway asks about a call.

import gleam/json
import gleam/list
import gleam/option.{None, Some}
import hub/company_people
import hub/context.{type Context, Context, McpTools}
import hub/mcp/caller.{Caller}
import hub/mcp/tools_support
import hub/support
import mcp_calls
import mcp_hub
import people
import rights
import sessions

const local = "personal/local"

fn claimed_in_team(ctx: Context, team: String) -> support.Turn {
  let question = support.fresh("question")
  let url =
    "/api/v1/teams/"
    <> team
    <> "/sessions/"
    <> support.fresh("s")
    <> "/messages"
  let body = [#("text", json.string(question))]
  let assert #(202, _) =
    support.send(
      ctx,
      support.post(url, support.access_token, support.fresh("key"), body),
    )
  let #(claim_key, body) = support.claim_until(ctx, question, 1000)
  support.Turn(
    id: support.text_of(body, "turn_id"),
    token: support.text_of(body, "token"),
    claim_key:,
  )
}

fn with_servers(ctx: Context) -> Context {
  let catalog = mcp_hub.catalog(ctx.db)
  let gateway = fn(_, _) { Error(mcp_calls.NoReply) }
  let keys = tools_support.keys(ctx.db)
  let mcp = McpTools(catalog:, keys:, gateway:, callback: None)
  Context(..ctx, mcp: Some(mcp))
}

pub fn a_turn_uses_the_servers_of_its_person_or_its_team_test() -> Nil {
  use db <- support.with_database
  use admin <- company_people.with_administrator(db)
  let member = people.local_user.id
  let team = company_people.team_of(db, admin, member)
  let other = company_people.team_of(db, admin, member)
  let ctx =
    support.in_sandbox(support.hub(db, None), support.fresh("box"))
    |> with_servers
  support.drain(ctx)

  let personal = support.claimed(ctx, support.fresh("s"))
  let assert Ok(Caller(person:, scopes:)) = caller.of_token(ctx, personal.token)
  assert person == member
  assert list.contains(scopes, local)
  assert list.contains(scopes, "company")
  assert list.contains(scopes, "team/" <> team)
  assert list.contains(scopes, "team/" <> other)

  // Others in the team did not give their own servers to it.
  let shared = claimed_in_team(ctx, team)
  // The agent of a team calls with the keys of the person who asked it.
  assert caller.of_token(ctx, shared.token)
    == Ok(Caller(person: member, scopes: ["company", "team/" <> team]))

  // Whoever leaves the team has no agent in it.
  let assert Ok(_) =
    rights.change_role(
      rights.postgres(db),
      scope: "team/" <> team,
      member:,
      role: None,
      seen: 1,
      person: admin,
    )
  assert caller.of_token(ctx, shared.token) == Error(mcp_hub.TurnOver)
  let assert Ok(Caller(scopes:, ..)) = caller.of_token(ctx, personal.token)
  assert !list.contains(scopes, "team/" <> team)
}

pub fn a_turn_that_has_ended_calls_nothing_test() -> Nil {
  use db <- support.with_database
  let ctx = support.hub(db, None)
  support.drain(ctx)
  let plain = support.claimed(ctx, support.fresh("s"))
  assert caller.of_token(ctx, plain.token)
    == Ok(Caller(person: people.local_user.id, scopes: []))
  let ctx = with_servers(ctx)
  let session_id = support.fresh("s")
  let turn = support.claimed(ctx, session_id)
  let assert Ok(_) = caller.of_token(ctx, turn.token)
  assert caller.of_token(ctx, turn.token <> "A") == Error(mcp_hub.NotSignedIn)
  assert caller.of_token(ctx, support.engine_token)
    == Error(mcp_hub.NotSignedIn)
  let assert Ok(_) =
    sessions.stop_turn(ctx.turns, session_id:, turn_id: turn.id)
  assert caller.of_token(ctx, turn.token) == Error(mcp_hub.TurnOver)
}
