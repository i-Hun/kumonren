//// Who a turn token stands for when the gateway asks about a call.

import ffi
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import hub/agent_support
import hub/company_people
import hub/context.{type Context, Context, McpTools}
import hub/delegation_support as split
import hub/mcp/caller.{Caller}
import hub/mcp/tools_support
import hub/own_servers
import hub/support
import hub/team_board/shared
import hub/team_board_support.{World} as board
import mcp_calls
import mcp_hub
import people
import rights
import sessions

const local = "personal/local"

fn claimed_in_team(context: Context, team: String) -> support.Turn {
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
      context,
      support.post(url, support.access_token, support.fresh("key"), body),
    )
  let #(claim_key, body) = support.claim_until(context, question, 1000)
  support.Turn(
    id: support.text_of(body, "turn_id"),
    token: support.text_of(body, "token"),
    claim_key:,
  )
}

fn with_servers(context: Context) -> Context {
  let catalog = mcp_hub.catalog(context.database)
  let gateway = fn(_, _) { Error(mcp_calls.NoReply) }
  let keys = tools_support.keys(context.database)
  let mcp =
    McpTools(
      catalog:,
      keys:,
      gateway:,
      timeout_ms: context.mcp_timeout_ms,
      callback: None,
      authorities: ffi.trust.system,
      own: own_servers.Policy(True, ffi.addresses),
    )
  Context(..context, mcp: Some(mcp))
}

pub fn a_turn_uses_the_servers_of_its_person_or_its_team_test() -> Nil {
  use database <- support.with_database
  use admin <- company_people.with_administrator(database)
  let member = people.local_user.id
  let team = company_people.team_of(database, admin, member)
  let other = company_people.team_of(database, admin, member)
  let context =
    support.in_sandbox(support.hub(database, None), support.fresh("box"))
    |> with_servers
  support.drain(context)

  let personal = support.claimed(context, support.fresh("s"))
  let assert Ok(Caller(person:, scopes:, ..)) =
    caller.of_token(context, personal.token)
  assert person == member
  assert list.contains(scopes, local)
  assert list.contains(scopes, "company")
  assert list.contains(scopes, "team/" <> team)
  assert list.contains(scopes, "team/" <> other)

  // Others in the team did not give their own servers to it.
  let shared = claimed_in_team(context, team)
  // The agent of a team calls with the keys of the person who asked it.
  assert caller.of_token(context, shared.token)
    == Ok(Caller(
      person: member,
      scopes: ["company", "team/" <> team],
      tools: None,
    ))

  // Whoever leaves the team has no agent in it.
  let assert Ok(_) =
    rights.change_role(
      rights.postgres(database),
      scope: "team/" <> team,
      member:,
      role: None,
      seen: 1,
      person: admin,
    )
  assert caller.of_token(context, shared.token) == Error(mcp_hub.TurnOver)
  let assert Ok(Caller(scopes:, ..)) = caller.of_token(context, personal.token)
  assert !list.contains(scopes, "team/" <> team)
}

pub fn the_gateway_refuses_an_executor_when_its_lead_stops_test() -> Nil {
  use plain <- board.with_world
  let context = with_servers(plain.context)
  let world = World(..plain, context:)
  let lead = split.lead(world)
  let assert [first, _] as parts = split.two()
  split.splits(context, lead.turn, parts)
  let #(executor, _) = split.take(context, first.title)
  let assert Ok(Caller(scopes:, ..)) = caller.of_token(context, executor.token)
  assert list.contains(scopes, "company")
  let path =
    "/api/v1/teams/"
    <> world.team
    <> "/sessions/"
    <> shared.conversation_name(1, lead.task)
    <> "/turns/"
    <> lead.turn.id
    <> "/stop"
  let assert #(200, _) = board.post(world, path, support.fresh("k"), [])
  // The engine already handed the request to the gateway. No split pass yet.
  assert caller.of_token(context, executor.token) == Error(mcp_hub.TurnOver)
}

/// A pending send record is not permission to use a different connection.
pub fn the_gateway_honours_the_written_agents_tools_test() -> Nil {
  use hub <- tools_support.hub(tools_support.Works)
  tools_support.publish(hub, tools_support.text("allow"))
  let name = support.fresh("agent")
  agent_support.publish(
    hub.database,
    "company",
    name,
    1,
    "tools: [" <> hub.server <> "/find]\n",
    "Find a customer.",
  )
  let session = support.fresh("session")
  let #(turn, _) = agent_support.asked(hub.context, session, "company/" <> name)
  let ask = fn(tool) {
    let reference = hub.server <> "/" <> tool
    let assert Ok(mcp_calls.New) =
      mcp_calls.start_call(
        hub.database,
        turn_id: turn.id,
        call_id: tool,
        tool: reference,
        arguments: "{}",
        session_id: session,
        address: None,
        place: Some("http://crm/mcp"),
        plan: None,
        limit: None,
      )
    let params =
      "{\"_meta\":{\"kumonren.dev/call\":\"" <> tool <> "\"},\"arguments\":{}}"
    tools_support.approve(hub, turn.token, reference, params, mcp_hub.allow)
  }
  assert ask("find") == Ok(mcp_hub.approved)
  assert ask("drop") == Ok(mcp_hub.not_approved)
}

pub fn a_turn_that_has_ended_calls_nothing_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  support.drain(context)
  let plain = support.claimed(context, support.fresh("s"))
  assert caller.of_token(context, plain.token)
    == Ok(Caller(person: people.local_user.id, scopes: [], tools: None))
  let context = with_servers(context)
  let session_id = support.fresh("s")
  let turn = support.claimed(context, session_id)
  let assert Ok(_) = caller.of_token(context, turn.token)
  assert caller.of_token(context, turn.token <> "A")
    == Error(mcp_hub.NotSignedIn)
  assert caller.of_token(context, support.engine_token)
    == Error(mcp_hub.NotSignedIn)
  let assert Ok(_) =
    sessions.stop_turn(context.turns, session_id:, turn_id: turn.id)
  assert caller.of_token(context, turn.token) == Error(mcp_hub.TurnOver)
}
