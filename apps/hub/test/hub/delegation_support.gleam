//// A lead turn that splits its work, through the routes of the engine and of
//// the board, and the turns of its executors.

import delegation
import exception
import gleam/dynamic/decode
import gleam/http
import gleam/json
import gleam/list
import gleam/string
import hub/api_session_support as browser
import hub/context.{type Context}
import hub/send_support
import hub/support.{type Turn, Turn}
import hub/team_board/shared
import hub/team_board_support.{type World} as board
import people
import tasks
import wisp/simulate

pub fn with_depth(context: Context, limit: Int, run: fn() -> Nil) -> Nil {
  let user = browser.sign_in(context)
  let path = "/api/v1/autonomy/delegation"
  let assert #(200, saved) =
    support.send(context, browser.ask(user, http.Get, path))
  let assert Ok(previous) =
    json.parse(saved, decode.at(["max_depth"], decode.int))
  let set = fn(limit) {
    let request =
      browser.ask(user, http.Put, path)
      |> browser.with_key(user.form_key)
      |> simulate.json_body(json.object([#("max_depth", json.int(limit))]))
    assert support.send(context, request) == #(204, "")
  }
  set(limit)
  use <- exception.defer(fn() { set(previous) })
  run()
}

pub fn background(
  context: Context,
  lead: Turn,
  call_id: String,
  work: delegation.Work,
) -> #(String, String) {
  let args =
    arguments([work], 60)
    |> string.replace("\"parts\":", "\"background\":true,\"parts\":")
  let receipt = send_support.content(named(context, lead, call_id, args))
  let part = {
    use handle <- decode.field("handle", decode.string)
    use attempt <- decode.field("attempt", decode.string)
    decode.success(#(handle, attempt))
  }
  let assert Ok([part]) =
    json.parse(receipt, decode.at(["parts"], decode.list(part)))
  part
}

/// Stopped and interrupted attempts can leave their lead running. Keep this
/// test's board out of the bounded worker batch used by later tests.
pub fn with_board(run: fn(World) -> Nil) -> Nil {
  use world <- board.with_world
  run(world)
  let assert Ok(cards) =
    tasks.list(world.context.tasks, board_id: "team/" <> world.team)
  use card <- list.each(cards)
  case
    card.status == tasks.Running
    && board.status(world, card.task_id) == "running"
  {
    True -> {
      let assert #(200, _) = board.act(world, card.task_id, "cancel", [])
      Nil
    }
    False -> Nil
  }
}

/// The title and, after a space, what the part is to do; `agent` may be "".
pub fn part(title: String, agent: String) -> delegation.Work {
  delegation.Work(title:, instructions: "Do " <> title, agent:, role: "")
}

/// Two parts with new titles.
pub fn two() -> List(delegation.Work) {
  [part(support.fresh("First"), ""), part(support.fresh("Second"), "")]
}

pub fn arguments(parts: List(delegation.Work), wait_minutes: Int) -> String {
  json.object([
    #(
      "parts",
      json.array(parts, fn(part) {
        let role = case part.role {
          "" -> []
          text -> [#("role", json.string(text))]
        }
        json.object([
          #("title", json.string(part.title)),
          #("instructions", json.string(part.instructions)),
          #("agent", json.string(part.agent)),
          ..role
        ])
      }),
    ),
    #("wait_minutes", json.int(wait_minutes)),
  ])
  |> json.to_string
}

/// The engine makes the call of the tool.
pub fn split(
  context: Context,
  turn: Turn,
  parts: List(delegation.Work),
) -> #(Int, String) {
  call(context, turn, arguments(parts, 60))
}

pub fn call(context: Context, turn: Turn, arguments: String) -> #(Int, String) {
  named(context, turn, "split", arguments)
}

pub fn named(
  context: Context,
  turn: Turn,
  id: String,
  arguments: String,
) -> #(Int, String) {
  support.call(context, turn, turn.token, "send", "send", [
    #("call_id", json.string(id)),
    #("tool", json.string("split_task")),
    #("arguments", json.string(arguments)),
  ])
}

/// The split is made and the lead waits for it, without an engine.
pub fn splits(
  context: Context,
  turn: Turn,
  parts: List(delegation.Work),
) -> Nil {
  assert split(context, turn, parts) == send_support.waiting
  let assert #(200, _) = send_support.wait(context, turn)
  Nil
}

/// The turn whose message holds `marker`, and what its engine got.
pub fn take(context: Context, marker: String) -> #(Turn, String) {
  take_within(context, marker, 100)
}

fn take_within(context: Context, marker: String, left: Int) -> #(Turn, String) {
  let assert True = left > 0
  let claim_key = support.fresh("claim")
  let #(status, body) = support.claim(context, claim_key)
  let found =
    status == 200 && string.contains(support.text_of(body, "question"), marker)
  case found {
    True -> #(
      Turn(
        id: support.text_of(body, "turn_id"),
        token: support.text_of(body, "token"),
        claim_key:,
      ),
      body,
    )
    False -> take_within(context, marker, left - 1)
  }
}

/// Whether an engine can still get a turn whose message holds `marker`. It
/// claims everything there is on the way: a turn that the hub gives up at its
/// claim answers 204 as an empty queue does, so it asks several times.
pub fn claimable(context: Context, marker: String) -> Bool {
  list.repeat(Nil, 8)
  |> list.any(fn(_) {
    let #(status, body) = support.claim(context, support.fresh("claim"))
    status == 200 && string.contains(support.text_of(body, "question"), marker)
  })
}

/// A task of the agent that the local user started, and the turn of its run.
pub type Lead {
  Lead(task: String, title: String, turn: Turn, claim: String)
}

pub fn lead(world: World) -> Lead {
  let title = support.fresh("Lead")
  let task = board.added(world, title, "agent")
  let assert #(200, _) = board.act(world, task, "start", board.at(0))
  let #(turn, claim) = take(world.context, title)
  Lead(task:, title:, turn:, claim:)
}

/// The same, started by Bo.
pub fn lead_of_bo(world: World) -> Lead {
  let title = support.fresh("Lead")
  let task = board.added(world, title, "agent")
  let assert #(200, _) =
    board.act_as(world, world.bo, task, "start", board.at(0))
  let #(turn, claim) = take(world.context, title)
  Lead(task:, title:, turn:, claim:)
}

pub fn finish(context: Context, turn: Turn, text: String) -> Nil {
  let answer = json.object([#("text", json.string(text))]) |> json.to_string
  let assert #(200, _) =
    support.call(context, turn, turn.token, "finish", "finish", [
      #("answer", json.string(answer)),
      #("private_draft", json.string("draft")),
    ])
  Nil
}

pub fn tools(claim: String) -> List(String) {
  let assert Ok(tools) =
    json.parse(claim, decode.at(["tools"], decode.list(decode.string)))
  tools
}

pub fn sandbox_name(claim: String) -> String {
  let assert Ok(name) =
    json.parse(claim, decode.at(["sandbox", "name"], decode.string))
  name
}

/// The conversation of the part of this position.
pub fn conversation(lead_turn_id: String, position: Int) -> String {
  shared.conversation_name(
    1,
    delegation.task_id(lead_turn_id, "split", position),
  )
}

/// The state of each turn in the conversation of a part.
pub fn part_states(world: World, lead: Lead, position: Int) -> List(String) {
  board.turns(world, people.local_user.id, conversation(lead.turn.id, position))
  |> list.map(fn(turn) { string.inspect(turn.state) })
}

/// How often the board has a task of this title.
pub fn tasks_named(world: World, title: String) -> Int {
  let assert #(200, listed) = board.get(world, board.board_path(world.team))
  list.length(string.split(listed, "\"" <> title <> "\"")) - 1
}
