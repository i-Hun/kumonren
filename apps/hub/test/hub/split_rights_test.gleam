//// An executor is never wider than who delegated to it (ADR-0080).

import gleam/http
import gleam/json
import gleam/list
import gleam/option.{Some}
import gleam/string
import hub/agent_support
import hub/context.{Context}
import hub/delegation_support as split
import hub/send_support
import hub/support
import hub/team_board_support.{type World} as board
import wisp/simulate

/// A new agent of the company with these tools, as `company/name`.
fn agent(world: World, tools: String) -> String {
  let name = support.fresh("a")
  agent_support.publish(world.db, "company", name, 1, tools, "Help.")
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

pub fn a_narrow_lead_starts_no_wider_executor_test() -> Nil {
  use world <- board.with_world
  let #(lead, claim) = lead_on(world, agent(world, narrow))
  assert list.contains(split.tools(claim), "split_task")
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
  agent_support.publish(world.db, "team/nobody", name, 1, "", "Help.")
  let good = split.part(support.fresh("Good"), "")
  let bad = split.part(support.fresh("Foreign"), "team/nobody/" <> name)
  let refused =
    send_support.content(split.split(world.context, lead, [good, bad]))
  assert string.starts_with(refused, "not split:")
  assert string.contains(refused, bad.title)
  assert split.tasks_named(world, good.title) == 0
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
  list.each([a_claim, b_claim], fn(claim) {
    let tools = split.tools(claim)
    assert !list.contains(tools, "split_task")
    assert list.all(tools, list.contains(split.tools(lead_claim), _))
  })
  let assert Ok(#(_, name)) = string.split_once(leading, "/")
  assert string.contains(a_claim, "\"name\":\"" <> name <> "\"")
  let refused = split.split(world.context, a, split.two())
  assert refused == #(403, "{\"error\":\"tool_denied\"}")
}

pub fn a_version_that_became_wider_runs_no_executor_test() -> Nil {
  use world <- board.with_world
  let #(lead, _) = lead_on(world, agent(world, narrow))
  let name = support.fresh("a")
  agent_support.publish(world.db, "company", name, 1, "", "Help.")
  let good = split.part(support.fresh("Good"), "")
  let grows = split.part(support.fresh("Grows"), "company/" <> name)
  split.splits(world.context, lead, [good, grows])
  agent_support.publish(
    world.db,
    "company",
    name,
    2,
    "tools: [send]\n",
    "Help.",
  )
  assert !split.claimable(world.context, grows.title)
}

const launcher = "launcher-0123456789abcdef0123456789abcdef"

/// What the launcher hears when the turn runs a command in its sandbox.
fn command(world: World, turn: support.Turn, claim: String) -> #(Int, String) {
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
  let assert #(204, _) = send("finish", [#("operation_id", id)])
  answer
}

/// A part whose own agent names no hosts, or more of them, still reaches only
/// what the agent of its lead names.
pub fn an_executor_reaches_no_host_that_its_lead_does_not_test() -> Nil {
  use world <- board.with_world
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
  assert command(world, turn, claim) == #(200, expected)
  split.finish(world.context, turn, "Done")
}

pub fn a_personal_conversation_gets_no_split_task_test() -> Nil {
  use world <- board.with_world
  let question = support.fresh("Alone")
  let path = "/api/v1/sessions/" <> support.fresh("s") <> "/messages"
  let request =
    simulate.request(http.Post, path)
    |> simulate.header("authorization", "Bearer " <> support.access_token)
    |> simulate.header("idempotency-key", support.fresh("k"))
    |> simulate.json_body(json.object([#("text", json.string(question))]))
  let assert #(202, _) = support.send(world.context, request)
  let #(turn, claim) = split.take(world.context, question)
  assert !list.contains(split.tools(claim), "split_task")
  assert split.split(world.context, turn, split.two())
    == #(403, "{\"error\":\"tool_denied\"}")
  // A claimed turn would keep the sandbox of the local user busy.
  split.finish(world.context, turn, "Done")
}

pub fn a_split_of_the_wrong_shape_starts_nothing_test() -> Nil {
  use world <- board.with_world
  let lead = split.lead(world)
  let one = split.part(support.fresh("Only"), "")
  let refused =
    send_support.content(split.split(world.context, lead.turn, [one]))
  assert string.starts_with(refused, "not split:")
  let garbled = send_support.content(split.call(world.context, lead.turn, "{}"))
  assert string.starts_with(garbled, "not split:")
  assert split.tasks_named(world, one.title) == 0
}
