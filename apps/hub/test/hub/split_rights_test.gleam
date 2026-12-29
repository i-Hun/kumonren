//// An executor is never wider than who delegated to it.

import delegation
import gleam/http
import gleam/json
import gleam/list
import gleam/option.{Some}
import gleam/string
import hub/agent_powers
import hub/agent_support
import hub/context.{Context}
import hub/delegation_support as split
import hub/keyed_get_support as fixture
import hub/send_support
import hub/split_parts
import hub/support
import hub/team_board_support.{type World} as board
import identity
import sessions
import skill_hub
import wisp/simulate

/// A new agent of the company with these tools, as `company/name`.
fn agent(world: World, tools: String) -> String {
  let name = support.fresh("a")
  agent_support.publish(world.database, "company", name, 1, tools, "Help.")
  "company/" <> name
}

/// A turn of a conversation of the team in which this agent answers.
fn lead_on(world: World, agent: String) -> #(support.Turn, String) {
  let question = support.fresh("Question")
  let path =
    "/api/v1/teams/"
    <> world.team
    <> "/sessions/"
    <> support.fresh("chat")
    <> "/messages"
  let request =
    support.post(path, support.access_token, support.fresh("k"), [
      #("text", json.string(question)),
      #("agent", json.string(agent)),
    ])
  let assert #(202, _) = support.send(world.context, request)
  split.take(world.context, question)
}

const narrow = "tools: [sandbox, split_task]\n"

pub fn a_preference_can_remove_but_never_grant_the_tool_test() -> Nil {
  let granted = fn(fields, offered) {
    let text = "---\nname: lead\ndescription: Lead.\n" <> fields <> "---\nHelp."
    let assert Some(agent) = skill_hub.agent([skill_hub.File("AGENT.md", text)])
    agent_powers.granted(Some(agent), offered, for_servers: fn(_) { False })
  }
  let offered = ["ask", "split_task", "control_executor"]
  let lead = ["sandbox", "split_task", "control_executor"]
  assert granted(narrow <> "delegation: disabled\n", offered) == ["sandbox"]
  assert granted(narrow, offered) == lead
  use mode <- list.each(["auto", "prefer", "orchestrator"])
  let field = "delegation: " <> mode <> "\n"
  assert granted(field <> "tools: [ask]\n", offered) == ["ask"]
  assert granted(field <> narrow, ["ask"]) == ["sandbox"]
  assert granted(field <> narrow, offered) == lead
}

fn stale(context: context.Context, turn: support.Turn) -> support.Turn {
  let assert Ok(grant) =
    identity.verify_turn_token(
      context.turn_key,
      context.clock,
      turn.token,
      turn.id,
    )
  let assert Ok(token) =
    identity.issue_turn_token(
      context.turn_key,
      context.clock,
      identity.Grant(..grant, tools: [
        "split_task",
        "control_executor",
        ..grant.tools
      ]),
      60,
    )
  support.Turn(..turn, token:)
}

fn refused_control(context: context.Context, turn: support.Turn) -> Nil {
  let request =
    support.call(context, turn, turn.token, "send", "send", [
      #("call_id", json.string("inspect")),
      #("tool", json.string("control_executor")),
      #(
        "arguments",
        json.string(
          "{\"action\":\"inspect\",\"handle\":\"p\",\"attempt\":\"t\"}",
        ),
      ),
    ])
  assert request == #(403, "{\"error\":\"tool_denied\"}")
}

pub fn disabled_refuses_even_a_stale_grant_test() -> Nil {
  use world <- board.with_world
  let name = agent(world, narrow <> "delegation: disabled\n")
  let #(lead, claim) = lead_on(world, name)
  assert !list.contains(split.tools(claim), "split_task")
  assert !list.contains(split.tools(claim), "control_executor")
  refused_control(world.context, stale(world.context, lead))
  assert !string.contains(claim, "\"specialists\"")
  let assert [first, _] as parts = split.two()
  assert split.split(world.context, stale(world.context, lead), parts)
    == #(403, "{\"error\":\"tool_denied\"}")
  assert split.tasks_named(world, first.title) == 0
}

pub fn the_catalog_shows_only_usable_agents_and_grants_nothing_test() -> Nil {
  use world <- board.with_world
  let scope = "team/" <> support.fresh("foreign")
  let name = support.fresh("specialist")
  let specialist = scope <> "/" <> name
  let hidden = support.fresh("hidden")
  let secret = support.fresh("secret")
  agent_support.publish(world.database, scope, name, 1, "", secret)
  agent_support.publish(world.database, scope, hidden, 1, "", "Hidden.")
  let wide = agent(world, "tools: [send]\n")
  let skilled = agent(world, "skills: [company/tone]\n")
  let share = fn(grant, seen) {
    let assert Ok(_) =
      skill_hub.change_access(
        skill_hub.postgres(world.database),
        scopes: [scope],
        scope:,
        name:,
        with: "team/" <> world.team,
        grant:,
        seen:,
        person: "other",
      )
    Nil
  }
  share(skill_hub.given, 0)
  let leading = agent(world, narrow <> "delegation: prefer\n")
  let #(lead, claim) = lead_on(world, leading)
  assert board.text(claim, ["delegation", "mode"]) == "prefer"
  assert string.contains(claim, specialist)
  assert string.contains(claim, "Version 1 of " <> scope)
  list.each([secret, hidden, wide, skilled], fn(text) {
    assert !string.contains(claim, text)
  })
  share(skill_hub.not_given, 1)
  let good = split.part(support.fresh("Good"), "")
  let revoked = split.part(support.fresh("Revoked"), specialist)
  let refused =
    send_support.content(split.split(world.context, lead, [good, revoked]))
  assert string.starts_with(refused, "not split:")
  assert split.tasks_named(world, good.title) == 0
  let #(_, next) = lead_on(world, leading)
  assert !string.contains(next, specialist)
}

pub fn a_narrow_lead_starts_no_wider_executor_test() -> Nil {
  use world <- board.with_world
  let #(lead, claim) = lead_on(world, agent(world, narrow))
  assert list.contains(split.tools(claim), "split_task")
  assert list.contains(split.tools(claim), "control_executor")
  let wide = agent(world, "tools: [sandbox, send]\n")
  let good = split.part(support.fresh("Good"), "")
  let bad = split.part(support.fresh("Wide"), wide)
  let refused =
    send_support.content(split.split(world.context, lead, [good, bad]))
  assert string.starts_with(refused, "not split:")
  assert string.contains(refused, bad.title)
  assert split.tasks_named(world, good.title) == 0
  assert split.tasks_named(world, bad.title) == 0
}

pub fn an_agent_that_the_person_may_not_use_refuses_the_split_test() -> Nil {
  use world <- board.with_world
  let #(lead, _) = lead_on(world, agent(world, narrow))
  let name = support.fresh("a")
  agent_support.publish(world.database, "team/nobody", name, 1, "", "Help.")
  let good = split.part(support.fresh("Good"), "")
  let bad = split.part(support.fresh("Foreign"), "team/nobody/" <> name)
  let refused =
    send_support.content(split.split(world.context, lead, [good, bad]))
  assert string.starts_with(refused, "not split:")
  assert string.contains(refused, bad.title)
  assert split.tasks_named(world, good.title) == 0
}

fn executor_grants(claim: String) -> List(String) {
  let #(restrictions, grants) =
    list.partition(split.tools(claim), fn(tool) { tool == "skills_read_only" })
  assert restrictions == ["skills_read_only"]
  grants
}

pub fn an_executor_has_no_more_than_its_lead_and_splits_nothing_test() -> Nil {
  use world <- board.with_world
  let leading = agent(world, narrow)
  let #(lead, lead_claim) = lead_on(world, leading)
  let same = split.part(support.fresh("Same"), "")
  let less = agent(world, "tools: [sandbox]\n")
  let smaller = split.part(support.fresh("Smaller"), less)
  split.splits(world.context, lead, [same, smaller])
  let #(a, a_claim) = split.take(world.context, same.title)
  let #(_, b_claim) = split.take(world.context, smaller.title)
  let lead_grants = split.tools(lead_claim)
  list.each([a_claim, b_claim], fn(claim) {
    let tools = executor_grants(claim)
    assert !list.contains(tools, "split_task")
    assert !list.contains(tools, "control_executor")
    assert list.all(tools, list.contains(lead_grants, _))
  })
  let assert Ok(#(_, name)) = string.split_once(leading, "/")
  assert string.contains(a_claim, "\"name\":\"" <> name <> "\"")
  refused_control(world.context, a)
  refused_control(world.context, stale(world.context, a))
  let refused = split.split(world.context, a, split.two())
  assert refused == #(403, "{\"error\":\"tool_denied\"}")
  assert split.split(world.context, stale(world.context, a), split.two())
    == #(403, "{\"error\":\"tool_denied\"}")
}

pub fn a_temporary_role_changes_only_the_instructions_of_its_part_test() -> Nil {
  use world <- board.with_world
  let leading = agent(world, narrow <> "delegation: orchestrator\n")
  let #(lead, claim) = lead_on(world, leading)
  assert board.text(claim, ["delegation", "mode"]) == "orchestrator"
  let assert [one, two] = split.two()
  let role = "Reviewer: tools: [send], skills: [company/tone]"
  let first = delegation.Work(..one, role:)
  let parts = [first, two]
  assert split.split(world.context, lead, parts) == send_support.waiting
  let changed = [delegation.Work(..first, role: "Tester"), two]
  let refused = send_support.content(split.split(world.context, lead, changed))
  assert string.starts_with(refused, "not split:")
  split.splits(world.context, lead, parts)
  let #(_, part) = split.take(world.context, first.title)
  let #(_, other) = split.take(world.context, two.title)
  assert string.contains(support.text_of(part, "question"), role)
  assert !string.contains(other, role)
  assert board.text(part, ["agent", "instructions"]) == "Help."
  assert board.text(part, ["agent", "name"])
    == board.text(claim, ["agent", "name"])
  assert string.contains(part, "\"skills\":false")
  assert executor_grants(part) == ["sandbox"]
  assert !string.contains(part, "\"specialists\"")
}

fn completed_parts(world: World) -> #(String, fn() -> #(Int, String)) {
  let #(lead, _) = lead_on(world, agent(world, narrow))
  let name = support.fresh("specialist")
  agent_support.publish(world.database, "company", name, 1, "", "Help.")
  let first = split.part(support.fresh("Named"), "company/" <> name)
  let second = split.part(support.fresh("Other"), "")
  let collect = fn() { split.split(world.context, lead, [first, second]) }
  assert collect() == send_support.waiting
  let #(a, _) = split.take(world.context, first.title)
  let #(b, _) = split.take(world.context, second.title)
  split.finish(world.context, a, "Specialist result")
  split.finish(world.context, b, "Other result")
  #(name, collect)
}

fn widen(world: World, name: String) -> Nil {
  agent_support.publish(
    world.database,
    "company",
    name,
    2,
    "tools: [send]\n",
    "Help.",
  )
}

pub fn a_wider_publication_does_not_hide_completed_answers_test() -> Nil {
  use world <- board.with_world
  let #(name, collect) = completed_parts(world)
  widen(world, name)
  let results = collect()
  assert string.contains(send_support.content(results), "Specialist result")
  assert string.contains(send_support.content(results), "Other result")
  assert collect() == results
}

pub fn a_wider_publication_does_not_change_a_replay_test() -> Nil {
  use world <- board.with_world
  let #(name, collect) = completed_parts(world)
  let results = collect()
  assert string.contains(send_support.content(results), "Specialist result")
  widen(world, name)
  assert collect() == results
}

pub fn a_version_that_became_wider_runs_no_executor_test() -> Nil {
  use world <- board.with_world
  let #(lead, _) = lead_on(world, agent(world, narrow))
  let name = support.fresh("a")
  agent_support.publish(world.database, "company", name, 1, "", "Help.")
  let good = split.part(support.fresh("Good"), "")
  let grows = split.part(support.fresh("Grows"), "company/" <> name)
  split.splits(world.context, lead, [good, grows])
  widen(world, name)
  assert !split.claimable(world.context, grows.title)
}

const launcher = "launcher-0123456789abcdef0123456789abcdef"

/// What the launcher hears when the turn runs a command in its sandbox.
fn command(
  world: World,
  turn: support.Turn,
  claim: String,
  check: fn(String, #(Int, String)) -> Nil,
) -> Nil {
  let context = Context(..world.context, launcher_token: Some(launcher))
  let send = fn(path, fields: List(#(String, String))) {
    let fields = list.map(fields, fn(f) { #(f.0, json.string(f.1)) })
    simulate.request(http.Post, "/internal/v1/sandbox-operations/" <> path)
    |> simulate.header("authorization", "Bearer " <> launcher)
    |> simulate.json_body(json.object(fields))
    |> support.send(context, _)
  }
  let id = string.replace(turn.id, "-", "") |> string.slice(0, 32)
  let answer =
    send("admit", [
      #("operation_id", id),
      #("turn_id", turn.id),
      #("token", turn.token),
      #("sandbox", split.sandbox_name(claim)),
      #("action", "command"),
    ])
  check(id, answer)
  let assert #(204, _) = send("finish", [#("operation_id", id)])
  Nil
}

/// A part whose own agent names no hosts, or more of them, still reaches only
/// what the agent of its lead names.
pub fn an_executor_reaches_no_host_that_its_lead_does_not_test() -> Nil {
  use world <- board.with_world
  use settings, _, secret <- fixture.configured
  let hub =
    Context(
      ..world.context,
      launcher_token: Some(fixture.launcher),
      keyed_get: fixture.transport(settings.keyed_get, secret),
    )
  use #(named, expected) <- list.each([
    #("[pypi.org]", "{\"hosts\":[\"pypi.org\"]}"),
    #("[]", "{\"hosts\":[]}"),
  ])
  let #(lead, _) =
    lead_on(world, agent(world, narrow <> "hosts: " <> named <> "\n"))
  let open = agent(world, "tools: [sandbox]\n")
  let wide =
    agent(world, "tools: [sandbox]\nhosts: [pypi.org, evil.example.com]\n")
  let first = split.part(support.fresh("Open"), open)
  let second = split.part(support.fresh("Wide"), wide)
  split.splits(world.context, lead, [first, second])
  use part <- list.each([first, second])
  let #(turn, claim) = split.take(world.context, part.title)
  command(world, turn, claim, fn(id, answer) {
    assert answer == #(200, expected)
    assert fixture.callback(
        hub,
        fixture.launcher,
        turn,
        id,
        split.sandbox_name(claim),
        fixture.host,
        "/status",
      ).0
      == 403
  })
  split.finish(world.context, turn, "Done")
}

pub fn a_personal_turn_that_compares_reports_gets_no_split_task_test() -> Nil {
  use world <- board.with_world
  let context = support.comparing(world.context)
  let question = support.fresh("Alone")
  let path = "/api/v1/sessions/" <> support.fresh("s") <> "/messages"
  let request =
    simulate.request(http.Post, path)
    |> simulate.header("authorization", "Bearer " <> support.access_token)
    |> simulate.header("idempotency-key", support.fresh("k"))
    |> simulate.json_body(json.object([#("text", json.string(question))]))
  let assert #(202, _) = support.send(context, request)
  let #(turn, claim) = split.take(context, question)
  assert !list.contains(split.tools(claim), "split_task")
  assert !list.contains(split.tools(claim), "control_executor")
  assert split.split(context, turn, split.two())
    == #(403, "{\"error\":\"tool_denied\"}")
  assert split.split(context, stale(context, turn), split.two())
    == #(403, "{\"error\":\"tool_denied\"}")
}

pub fn a_split_of_the_wrong_shape_starts_nothing_test() -> Nil {
  use world <- board.with_world
  let lead = split.lead(world)
  let one = split.part(support.fresh("Only"), "")
  let refused = send_support.content(split.split(world.context, lead.turn, []))
  let invalid =
    string.replace(
      split.arguments([one], 60),
      "\"parts\":",
      "\"background\":1,\"parts\":",
    )
  let rejected =
    send_support.content(split.call(world.context, lead.turn, invalid))
  assert string.starts_with(rejected, "not split:")
  assert string.starts_with(refused, "not split:")
  let garbled = send_support.content(split.call(world.context, lead.turn, "{}"))
  assert string.starts_with(garbled, "not split:")
  assert split.tasks_named(world, one.title) == 0
}

pub fn a_lead_that_may_no_longer_split_wakes_to_its_stopped_parts_test() -> Nil {
  use world <- board.with_world
  let name = support.fresh("a")
  agent_support.publish(world.database, "company", name, 1, narrow, "Help.")
  let #(lead, _) = lead_on(world, "company/" <> name)
  let part = split.part(support.fresh("Slow"), "")
  split.splits(world.context, lead, [part])
  agent_support.publish(
    world.database,
    "company",
    name,
    2,
    "tools: [sandbox]\n",
    "Help.",
  )
  split_parts.pass(world.context)
  split_parts.pass(world.context)
  let assert Ok(Some(stored)) =
    delegation.find(world.database, lead.id, "split")
  assert stored.closed
  // The next claim ends it at once: it does not wait out its deadline.
  assert ended(world, stored.lead_session_id, lead.id, 100)
    == sessions.Failed("agent_not_available")
}

/// Claims, as engines do, until the hub has ended this turn.
fn ended(
  world: World,
  session_id: String,
  turn_id: String,
  left: Int,
) -> sessions.State {
  let assert True = left > 0
  let _ = support.claim(world.context, support.fresh("claim"))
  let assert Ok(entries) =
    sessions.read_session(world.context.turns, session_id)
  let assert [sessions.Entry(turn: Some(turn), ..)] = entries
  assert turn.turn_id == turn_id
  case turn.state {
    sessions.Running -> ended(world, session_id, turn_id, left - 1)
    sessions.Waiting
    | sessions.Stopping
    | sessions.Stopped
    | sessions.Done(..)
    | sessions.Failed(..) -> turn.state
  }
}
