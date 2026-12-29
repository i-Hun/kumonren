//// A team of two members with sandboxes, and the calls of its board.

import gleam/dynamic/decode
import gleam/http
import gleam/json.{type Json}
import gleam/option.{type Option, Some}
import gleam/string
import hub/company_people
import hub/context.{type Context}
import hub/support
import hub/team_board
import people.{type Person}
import pog
import rights
import sessions
import task_models
import tasks
import wisp.{type Response}
import wisp/simulate

/// The local user and Bo are the members of `team`.
pub type World {
  World(
    context: Context,
    database: pog.Connection,
    admin: String,
    team: String,
    bo: Person,
  )
}

pub fn with_world(run: fn(World) -> Nil) -> Nil {
  use world <- without_model
  set_default(world)
  run(world)
}

pub fn set_default(world: World) -> Nil {
  let assert Ok(_) =
    task_models.configure(
      world.database,
      "team/" <> world.team,
      Some(world.context.model),
      support.fresh("default"),
    )
  Nil
}

pub fn without_model(run: fn(World) -> Nil) -> Nil {
  use database <- support.with_database
  use admin <- company_people.with_administrator(database)
  let context = support.with_sandboxes(support.hub(database, option.None))
  support.drain(context)
  let team = company_people.team_of(database, admin, people.local_user.id)
  let bo = company_people.someone(database, "Bo")
  let assert Ok(_) =
    rights.change_role(
      rights.postgres(database),
      scope: "team/" <> team,
      member: bo.id,
      role: Some(rights.Member),
      seen: 0,
      person: admin,
    )
  run(World(context:, database:, admin:, team:, bo:))
  // Turns left behind would be the next claim of another test.
  support.drain(context)
}

pub fn leave(world: World, member: String) -> Nil {
  let assert Ok(_) =
    rights.change_role(
      rights.postgres(world.database),
      scope: "team/" <> world.team,
      member:,
      role: option.None,
      seen: 1,
      person: world.admin,
    )
  Nil
}

pub fn board_path(team: String) -> String {
  "/api/v1/teams/" <> team <> "/board"
}

pub fn get(world: World, url: String) -> #(Int, String) {
  let request =
    simulate.request(http.Get, url)
    |> simulate.header("authorization", "Bearer " <> support.access_token)
  support.send(world.context, request)
}

pub fn post(
  world: World,
  url: String,
  key: String,
  body: List(#(String, Json)),
) -> #(Int, String) {
  support.send(
    world.context,
    support.post(url, support.access_token, key, body),
  )
}

pub fn create(world: World, title: String, assignee: String) -> #(Int, String) {
  post(world, board_path(world.team), support.fresh("k"), [
    #("title", json.string(title)),
    #("body", json.string("Body of " <> title)),
    #("assignee", json.string(assignee)),
  ])
}

/// The id of a new task.
pub fn added(world: World, title: String, assignee: String) -> String {
  let assert #(200, body) = create(world, title, assignee)
  text(body, ["task", "id"])
}

pub fn read(world: World, task: String) -> String {
  let assert #(200, body) = get(world, board_path(world.team) <> "/" <> task)
  body
}

pub fn status(world: World, task: String) -> String {
  text(read(world, task), ["task", "status"])
}

pub fn revision(world: World, task: String) -> Int {
  let assert Ok(number) =
    json.parse(read(world, task), decode.at(["task", "revision"], decode.int))
  number
}

pub fn text(body: String, path: List(String)) -> String {
  let assert Ok(value) = json.parse(body, decode.at(path, decode.string))
  value
}

fn confirmed(
  world: World,
  task: String,
  action: String,
  fields: List(#(String, Json)),
) -> List(#(String, Json)) {
  case action {
    "start" | "schedule" -> {
      let assert Ok(card) =
        tasks.get(world.context.tasks, "team/" <> world.team, task)
      case card.assignee, card.model {
        Some("agent"), Some(model) -> [#("model", json.string(model)), ..fields]
        _, _ -> fields
      }
    }
    _ -> fields
  }
}

/// An action of the local user.
pub fn act(
  world: World,
  task: String,
  action: String,
  fields: List(#(String, Json)),
) -> #(Int, String) {
  let url = board_path(world.team) <> "/" <> task <> "/actions"
  let fields = confirmed(world, task, action, fields)
  post(world, url, support.fresh("k"), [
    #("action", json.string(action)),
    ..fields
  ])
}

pub fn at(revision: Int) -> List(#(String, Json)) {
  [#("revision", json.int(revision))]
}

/// An assignment by the local user, who saw the assignment number `seen`.
pub fn assign(
  world: World,
  task: String,
  assignee: String,
  seen: Int,
) -> #(Int, String) {
  act(world, task, "assign", [
    #("assignee", json.string(assignee)),
    #("assignment", json.int(seen)),
  ])
}

/// The local user writes into the conversation of a run.
pub fn say(world: World, conversation: String, message: String) -> Nil {
  let url =
    "/api/v1/teams/"
    <> world.team
    <> "/sessions/"
    <> conversation
    <> "/messages"
  let assert #(202, _) =
    post(world, url, support.fresh("k"), [#("text", json.string(message))])
  Nil
}

/// An action of a member who has no token of the public API.
pub fn act_as(
  world: World,
  person: Person,
  task: String,
  action: String,
  fields: List(#(String, Json)),
) -> #(Int, String) {
  let fields = confirmed(world, task, action, fields)
  let request =
    simulate.request(http.Post, "/")
    |> simulate.header("idempotency-key", support.fresh("k"))
    |> simulate.json_body(
      json.object([#("action", json.string(action)), ..fields]),
    )
  answer(team_board.act(request, world.context, person, world.team, task))
}

pub fn answer(response: Response) -> #(Int, String) {
  #(response.status, simulate.read_body(response))
}

/// The engine claims turns until the one whose message holds `marker`.
pub fn engine_takes(world: World, marker: String) -> #(support.Turn, String) {
  take(world.context, marker, 100)
}

fn take(
  context: Context,
  marker: String,
  left: Int,
) -> #(support.Turn, String) {
  let assert True = left > 0
  let claim_key = support.fresh("claim")
  let #(status, body) = support.claim(context, claim_key)
  // 204: the hub refused a turn that another test left, as of one who left.
  let question = case status {
    204 -> ""
    _ -> support.text_of(body, "question")
  }
  case string.contains(question, marker) {
    True -> {
      let turn =
        support.Turn(
          id: support.text_of(body, "turn_id"),
          token: support.text_of(body, "token"),
          claim_key:,
        )
      #(turn, question)
    }
    False -> take(context, marker, left - 1)
  }
}

pub fn complete(world: World, turn: support.Turn, answer: String) -> Nil {
  let assert Ok(_) =
    sessions.complete_turn(
      world.context.turns,
      turn_id: turn.id,
      claim_number: 1,
      answer:,
      private_draft: "the private draft",
    )
  Nil
}

/// The turns in the conversation that a member has under this name.
pub fn turns(
  world: World,
  person: String,
  name: String,
) -> List(sessions.Turn) {
  let assert Ok(session) =
    rights.find_team_session(
      rights.postgres(world.database),
      person:,
      team: world.team,
      name:,
    )
  let assert Ok(entries) =
    sessions.read_session(world.context.turns, session_id: session)
  option.values(entries |> entry_turns)
}

fn entry_turns(entries: List(sessions.Entry)) -> List(Option(sessions.Turn)) {
  case entries {
    [] -> []
    [entry, ..rest] -> [entry.turn, ..entry_turns(rest)]
  }
}
