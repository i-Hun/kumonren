//// A personal card with a standing change opens its own pull request from the
//// owner's one request: PostgreSQL, the owner's board API, real engine claims
//// and the gateway's question to the hub. Only GitHub is simulated.

import change_github
import change_observation.{
  type Progress, type Target, Complete, More, Moved, Reader, Target,
}
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/option.{Some}
import gleam/string
import hub/agent_support
import hub/api_session_support as browser
import hub/autonomy
import hub/company_people
import hub/context.{Context}
import hub/delegation_support as turns
import hub/mcp/tools_support.{type Hub, Hub, Says, Works}
import hub/message_intake
import hub/support.{type Turn}
import hub/task_change_test as fixture
import hub/team_board/due
import hub/team_board/settle
import hub/team_board_support as board
import mcp_hub
import task_changes
import task_personal
import tasks

const base = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"

const head = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"

const newer = "cccccccccccccccccccccccccccccccccccccccc"

type World {
  World(hub: Hub, owner: String, browser: browser.Browser, reviewer: String)
}

fn world(run: fn(World) -> Nil) -> Nil {
  use plain <- tools_support.hub_at(autonomy.Full, Works, fn(_) { Nil })
  let sandboxed = support.with_sandboxes(plain.context)
  let #(signed_in, user, id) = browser.company(sandboxed, "Owner")
  let assert Some(provider) = signed_in.company
  let context =
    Context(
      ..company_people.hub_of(signed_in, provider),
      autonomy: autonomy.Full,
    )
  let hub = forge(Hub(..plain, context:))
  let name = support.fresh("reviewer")
  agent_support.publish(
    hub.database,
    "company",
    name,
    1,
    "",
    "Review the code.",
  )
  support.drain(context)
  run(World(hub, id, user, "company/" <> name))
  support.drain(context)
  switch(hub, mcp_hub.off)
}

fn switch(hub: Hub, to: mcp_hub.Switch) -> Nil {
  let assert Ok(_) =
    mcp_hub.switch_server(
      mcp_hub.catalog(hub.database),
      "company",
      "forge",
      to,
      "local",
    )
  Nil
}

fn forge(hub: Hub) -> Hub {
  let forge = Hub(..hub, server: "forge")
  let tools =
    [
      "search_repositories", "get_commit", "list_pull_requests",
      "pull_request_read", "actions_list", "create_pull_request",
    ]
    |> list.map(fn(name) {
      let mode = case name {
        "create_pull_request" -> "ask"
        _ -> "allow"
      }
      "{\"name\":\""
      <> name
      <> "\",\"description\":\"PR\",\"input_schema\":{},\"output_schema\":{\"type\":\"string\"},\"mode\":\""
      <> mode
      <> "\"}"
    })
  tools_support.publish(
    forge,
    "{\"url\":\"http://forge/mcp\",\"protocol\":\"2025-11-25\",\"key\":\"shared\",\"description\":\"Forge\",\"tools\":["
      <> string.join(tools, ",")
      <> "]}",
  )
  switch(forge, mcp_hub.on)
  forge
}

fn change_field() -> #(String, json.Json) {
  #(
    "change",
    json.object([
      #("owner", json.string("shop")),
      #("repo", json.string("prices")),
      #("repository_id", json.int(42)),
      #("base", json.string("main")),
      #("workflows", json.array([99], json.int)),
    ]),
  )
}

fn policy(world: World, extra: List(#(String, json.Json))) -> String {
  let config =
    json.object(list.append(
      [
        #("reviewer", json.string(world.reviewer)),
        #("checks", json.array(["totals"], json.string)),
        #("max_attempts", json.int(9)),
        #("deadline", json.int(4_000_000_000)),
        #("budget_micro", json.int(1_000_000)),
      ],
      extra,
    ))
  "[agent-review]\n" <> json.to_string(config) <> "\nExport the totals."
}

fn add(world: World, title: String, body: String) -> #(Int, String) {
  let request =
    support.post("/api/v1/board", "", support.fresh("key"), [
      #("title", json.string(title)),
      #("body", json.string(body)),
      #("model", json.string(support.model)),
      #("assignee", json.string("agent")),
    ])
    |> browser.with_cookie(world.browser.cookie)
    |> browser.with_key(world.browser.form_key)
  support.send(world.hub.context, request)
}

/// The card, its title and the first attempt's turn with its claim.
fn begin(world: World, body: String) -> #(String, String, Turn, String) {
  let title = support.fresh("Export")
  let assert #(200, created) = add(world, title, body)
  let id = board.text(created, ["task", "id"])
  due.pass(world.hub.context)
  let #(worker, claim) = turns.take(world.hub.context, title)
  #(id, title, worker, claim)
}

fn card(world: World, id: String) -> tasks.Task {
  let assert Ok(found) =
    tasks.get(world.hub.context.tasks, "person/" <> world.owner, id)
  found
}

/// Ends the attempt and takes the next one of the same card.
fn rework(world: World, title: String, worker: Turn) -> #(Turn, String) {
  turns.finish(
    world.hub.context,
    worker,
    "Test result: " <> support.fresh("done"),
  )
  settle.pass(world.hub.context)
  settle.pass(world.hub.context)
  turns.take(world.hub.context, title)
}

fn call(
  world: World,
  turn: Turn,
  id: String,
  tool: String,
  arguments: String,
) -> #(Int, String) {
  support.call(world.hub.context, turn, turn.token, "send", "step", [
    #("call_id", json.string(id)),
    #("tool", json.string(tool)),
    #("arguments", json.string(arguments)),
    #("whole", json.bool(True)),
  ])
}

/// One MCP call of the turn whose server answers with `answer`.
fn step(
  world: World,
  turn: Turn,
  id: String,
  line: String,
  answer: String,
) -> String {
  let says =
    Says(
      "\"result\":{\"content\":[{\"type\":\"text\",\"text\":"
      <> json.to_string(json.string(answer))
      <> "}]}",
    )
  let hub = tools_support.answering(world.hub, says)
  let #(status, body) = call(World(..world, hub:), turn, id, "call_tool", line)
  assert status == 200
  support.text_of(body, "content")
}

fn commit(sha: String) -> String {
  json.object([
    #("sha", json.string(sha)),
    #("html_url", json.string("https://github.com/shop/prices/commit/" <> sha)),
  ])
  |> json.to_string
}

const repository =
  "{\"total_count\":1,\"incomplete_results\":false,\"items\":[{\"id\":42,\"full_name\":\"shop/prices\",\"private\":false,\"fork\":false,\"archived\":false}]}"

fn read_change(world: World, turn: Turn) -> #(Int, String) {
  fixture.change(world.hub.context, turn, [])
}

fn number(body: String, field: String) -> Int {
  let assert Ok(value) = json.parse(body, decode.at([field], decode.int))
  value
}

/// The engine reads both heads and the hub completes the pin from its own
/// records. Returns the operation.
fn complete(world: World, turn: Turn, id: String) -> String {
  let assert #(200, found) = read_change(world, turn)
  assert support.text_of(found, "operation") == ""
  let assert Ok([base_line, head_line]) =
    json.parse(found, decode.at(["reads"], decode.list(decode.string)))
  let base_call = support.fresh("base")
  let head_call = support.fresh("head")
  let _ = step(world, turn, base_call, base_line, commit(base))
  let _ = step(world, turn, head_call, head_line, commit(head))
  let assert #(200, pinned) =
    fixture.change(world.hub.context, turn, [
      #("task", json.string(id)),
      #("base_call", json.string(base_call)),
      #("head_call", json.string(head_call)),
    ])
  support.text_of(pinned, "operation")
}

/// The engine's publication of a new pin up to the recorded dispatch. Returns
/// the list and the call that creates the pull request.
fn intend(
  world: World,
  turn: Turn,
  id: String,
  operation: String,
) -> #(String, String) {
  let assert Ok(pin) = change_github.pin(id, operation)
  let plan = change_github.plan(pin)
  let #(list_id, lines) = change_github.publication(id, operation, plan)
  let assert #(200, ready) = call(world, turn, list_id, "call_tools", lines)
  assert support.text_of(ready, "state") == "ready"
  let _ = step(world, turn, list_id <> "/1", plan.repository, repository)
  let _ = step(world, turn, list_id <> "/2", plan.base, commit(base))
  let _ = step(world, turn, list_id <> "/3", plan.head, commit(head))
  let _ = step(world, turn, list_id <> "/4", plan.lookup, "[]")
  let assert #(200, _) =
    fixture.change(
      world.hub.context,
      turn,
      fixture.dispatch(id, list_id, lines),
    )
  #(list_id, plan.create)
}

/// The publication that the engine makes for a new pin, create included.
fn publish(world: World, turn: Turn, id: String, operation: String) -> Nil {
  let #(list_id, create) = intend(world, turn, id, operation)
  let _ = step(world, turn, list_id <> "/5", create, "{}")
  Nil
}

fn detail(pin: change_github.Pin, at: String) -> String {
  let side = fn(ref, sha) {
    json.object([
      #("repo", json.object([#("full_name", json.string("shop/prices"))])),
      #("ref", json.string(ref)),
      #("sha", json.string(sha)),
    ])
  }
  json.object([
    #("number", json.int(7)),
    #("state", json.string("open")),
    #("html_url", json.string("https://github.com/shop/prices/pull/7")),
    #("head", side(pin.branch, at)),
    #("base", side(pin.base, pin.start)),
  ])
  |> json.to_string
}

fn runs(
  pin: change_github.Pin,
  at: String,
  run: Int,
  status: String,
  conclusion: String,
) -> String {
  json.object([
    #("total_count", json.int(1)),
    #(
      "workflow_runs",
      json.preprocessed_array([
        json.object([
          #("id", json.int(run)),
          #("workflow_id", json.int(99)),
          #("pull_requests", json.array([7], json.int)),
          #("head_branch", json.string(pin.branch)),
          #("head_sha", json.string(at)),
          #("event", json.string("pull_request")),
          #(
            "html_url",
            json.string(
              "https://github.com/shop/prices/actions/runs/"
              <> string.inspect(run),
            ),
          ),
          #("status", json.string(status)),
          #("conclusion", json.string(conclusion)),
        ]),
      ]),
    ),
  ])
  |> json.to_string
}

type Ci {
  Ci(head: String, run: Int, status: String, conclusion: String)
}

/// The engine's observation loop against the hub's own protocol.
fn observe(
  world: World,
  turn: Turn,
  id: String,
  operation: String,
  ci: Ci,
) -> String {
  let assert Ok(pin) = change_github.pin(id, operation)
  let target = Target(id, operation, pin, turn.id)
  let assert #(200, found) = read_change(world, turn)
  let assert Ok(progress) =
    change_observation.start(target, support.text_of(found, "state"))
  follow(world, turn, target, number(found, "version"), progress, ci, True)
}

fn follow(
  world: World,
  turn: Turn,
  target: Target,
  version: Int,
  progress: Progress,
  ci: Ci,
  start: Bool,
) -> String {
  let fields = fixture.save(target.task, version, progress.state)
  let fields = case start {
    True -> [#("start", json.bool(True)), ..fields]
    False -> fields
  }
  let assert #(200, saved) = fixture.change(world.hub.context, turn, fields)
  case progress {
    Complete(state) -> state
    Moved(state) -> state
    More(state, stage) -> {
      let prefix = support.text_of(saved, "observation")
      let pin = target.pin
      let read = fn(suffix, line) {
        let answer = case suffix {
          "repo" -> repository
          "lookup" -> "[" <> detail(pin, ci.head) <> "]"
          "detail" -> detail(pin, ci.head)
          "runs" -> runs(pin, ci.head, ci.run, ci.status, ci.conclusion)
          _ -> "[]"
        }
        let content = step(world, turn, prefix <> suffix, line, answer)
        change_observation.answer(content)
      }
      let assert Ok(next) =
        change_observation.next(
          target,
          state,
          stage,
          Reader(read, fn(problem) { problem }),
        )
      follow(world, turn, target, number(saved, "version"), next, ci, False)
    }
  }
}

/// Every send that the gateway let through since the last count.
fn sends(world: World) -> Int {
  case process.receive(world.hub.sent, 0) {
    Ok(Nil) -> 1 + sends(world)
    Error(Nil) -> 0
  }
}

/// Reads, repository check and branch reads before the create, then the create.
const sends_of_first_publication = 7

pub fn one_request_opens_one_pull_request_and_waits_for_green_checks_test() -> Nil {
  use world <- world
  let #(id, title, first, claim) = begin(world, policy(world, [change_field()]))
  assert string.contains(claim, "task-" <> change_github.task_key(id))
  // Nothing was published yet, so the card cannot finish.
  let #(second, claim) = rework(world, title, first)
  assert string.contains(claim, "no pull request yet")
  let _ = sends(world)
  let operation = complete(world, second, id)
  let assert Ok(pin) = change_github.pin(id, operation)
  assert pin.pull == 0 && pin.start == base && pin.head == head
  publish(world, second, id, operation)
  assert sends(world) == sends_of_first_publication
  // Interrupted after the create was recorded: the next attempt only reads.
  let #(third, claim) = rework(world, title, second)
  assert string.contains(claim, "no change evidence from this attempt")
  let _ = observe(world, third, id, operation, Ci(head, 5, "in_progress", ""))
  // A repeated refresh changes nothing.
  let _ = observe(world, third, id, operation, Ci(head, 5, "in_progress", ""))
  let #(fourth, claim) = rework(world, title, third)
  assert string.contains(claim, "check not finished: workflow 99")
  let _ =
    observe(world, fourth, id, operation, Ci(head, 5, "completed", "failure"))
  let #(fifth, claim) = rework(world, title, fourth)
  assert string.contains(claim, "failed check: workflow 99, run 5")
  // The agent pushed a fix to the same branch.
  let state =
    observe(world, fifth, id, operation, Ci(newer, 6, "completed", "success"))
  assert string.contains(state, newer)
  turns.finish(world.hub.context, fifth, "Test result: fixed")
  settle.pass(world.hub.context)
  let #(_, prompt) = turns.take(world.hub.context, "Review " <> id)
  assert string.contains(
    prompt,
    "Change: https://github.com/shop/prices/pull/7 at head cccc",
  )
  assert card(world, id).status == tasks.Review
  let #(_, chat) = fixture.start(world.hub.context, world.owner)
  assert read_change(world, chat).0 == 409
}

pub fn only_the_cards_own_attempt_holds_the_standing_change_test() -> Nil {
  use world <- world
  let #(id, _, worker, _) = begin(world, policy(world, [change_field()]))
  // The owner's chat sees no pinned change, not even through the operator.
  let #(_, chat) = fixture.start(world.hub.context, world.owner)
  assert read_change(world, chat).0 == 409
  assert task_changes.pin(
      world.hub.database,
      "person/" <> world.owner,
      id,
      fixture.operation,
    )
    == Error(task_changes.Conflict)
  let operation = complete(world, worker, id)
  assert read_change(world, chat).0 == 409
  // The attempt cannot open a pull request beside the canonical plan.
  let assert Ok(pin) = change_github.pin(id, operation)
  let create = change_github.plan(pin).create
  let _ = sends(world)
  let _ = call(world, worker, "direct", "call_tool", create)
  assert sends(world) == 0
  // A tool that is switched off stays off.
  switch(world.hub, mcp_hub.off)
  let #(list_id, lines) =
    change_github.publication(id, operation, change_github.plan(pin))
  let _ = call(world, worker, list_id, "call_tools", lines)
  assert fixture.change(
      world.hub.context,
      worker,
      fixture.dispatch(id, list_id, lines),
    ).0
    == 403
  assert sends(world) == 0
}

pub fn an_automated_correction_takes_the_standing_change_away_test() -> Nil {
  use world <- world
  let #(id, _, worker, _) = begin(world, policy(world, [change_field()]))
  let operation = complete(world, worker, id)
  let #(list_id, create) = intend(world, worker, id, operation)
  // An event arrives between the intent and the send.
  let assert Ok(task_personal.Bound(session, _)) =
    task_personal.opening(
      world.hub.database,
      "person/" <> world.owner,
      id,
      card(world, id).claim_no,
    )
  let assert Ok(_) =
    world.hub.context.accept_with_choice(
      session,
      "trigger",
      "Activity",
      world.owner,
      message_intake.Automation(message_intake.Operator),
    )
  let _ = sends(world)
  let _ = call(world, worker, list_id <> "/5", "call_tool", create)
  assert sends(world) == 0
}

fn comment(world: World, id: String, text: String) -> Nil {
  let request =
    support.post(
      "/api/v1/board/" <> id <> "/comments",
      "",
      support.fresh("key"),
      [#("action", json.string("add")), #("text", json.string(text))],
    )
    |> browser.with_cookie(world.browser.cookie)
    |> browser.with_key(world.browser.form_key)
  let assert #(200, _) = support.send(world.hub.context, request)
  Nil
}

pub fn the_owners_comment_before_the_pin_keeps_the_standing_change_test() -> Nil {
  use world <- world
  let title = support.fresh("Export")
  let assert #(200, created) =
    add(world, title, policy(world, [change_field()]))
  let id = board.text(created, ["task", "id"])
  comment(world, id, "Use CSV.")
  due.pass(world.hub.context)
  let #(worker, _) = turns.take(world.hub.context, title)
  let _ = sends(world)
  let operation = complete(world, worker, id)
  publish(world, worker, id, operation)
  assert sends(world) == sends_of_first_publication
}

pub fn the_owners_comment_before_the_create_keeps_the_standing_change_test() -> Nil {
  use world <- world
  let #(id, _, worker, _) = begin(world, policy(world, [change_field()]))
  let operation = complete(world, worker, id)
  let #(list_id, create) = intend(world, worker, id, operation)
  comment(world, id, "Use CSV.")
  let _ = sends(world)
  let _ = step(world, worker, list_id <> "/5", create, "{}")
  assert sends(world) == 1
}

pub fn only_a_personal_card_from_the_board_can_carry_a_change_test() -> Nil {
  use world <- world
  let refused = fn(field: json.Json) {
    let body = policy(world, [#("change", field)])
    let #(status, answer) = add(world, support.fresh("bad"), body)
    assert status != 200
    assert string.contains(answer, "agent_review")
  }
  let fields = fn(base: String, workflows: List(Int)) {
    [
      #("owner", json.string("shop")),
      #("repo", json.string("prices")),
      #("repository_id", json.int(42)),
      #("base", json.string(base)),
      #("workflows", json.array(workflows, json.int)),
    ]
  }
  refused(json.null())
  refused(json.object(fields("main", [])))
  refused(json.object(fields("..", [99])))
  refused(
    json.object(list.append(fields("main", [99]), [#("pull", json.int(7))])),
  )
  // A card that an agent adds with the same text gets nothing.
  let #(_, chat) = fixture.start(world.hub.context, world.owner)
  let task = fn(action, fields) {
    support.call(world.hub.context, chat, chat.token, "tasks", action, [
      #("action", json.string(action)),
      ..fields
    ])
  }
  let #(status, added) =
    task("add", [
      #("title", json.string("Mine")),
      #("body", json.string(policy(world, [change_field()]))),
    ])
  assert status == 422 as added
  assert read_change(world, chat).0 == 409
}

pub fn a_chat_that_starts_the_card_gets_no_standing_change_test() -> Nil {
  use world <- world
  let #(id, _, worker, _) = begin(world, policy(world, [change_field()]))
  let #(_, chat) = fixture.start(world.hub.context, world.owner)
  turns.finish(world.hub.context, worker, "Test result: nothing yet")
  settle.pass(world.hub.context)
  settle.pass(world.hub.context)
  // A chat cannot claim such a card at all.
  let #(status, _) =
    support.call(world.hub.context, chat, chat.token, "tasks", "start", [
      #("action", json.string("start")),
      #("task", json.string(id)),
    ])
  assert status == 409
  assert read_change(world, chat).0 == 409
}

pub fn a_later_turn_of_the_cards_conversation_gets_no_standing_change_test() -> Nil {
  use world <- world
  let #(id, _, worker, _) = begin(world, policy(world, [change_field()]))
  let assert Ok(task_personal.Bound(session, _)) =
    task_personal.opening(
      world.hub.database,
      "person/" <> world.owner,
      id,
      card(world, id).claim_no,
    )
  turns.finish(world.hub.context, worker, "Test result: nothing yet")
  // The owner writes in the card's conversation, before the card settled.
  let text = support.fresh("follow-up")
  let assert Ok(_) =
    world.hub.context.accept_message(session, text, text, world.owner)
  let #(later, _) = turns.take(world.hub.context, text)
  assert read_change(world, later).0 == 409
}
