//// The limits of a team and of its cards: what is asked and accepted
//// under them, also for work that was queued before, and who sets them.

import audit
import autonomy_ceiling
import gleam/dict
import gleam/dynamic/decode
import gleam/http.{Get, Put}
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import hub/action_log_support as log
import hub/api_session_support as browser
import hub/autonomy.{Critical, Full, Read, Reversible}
import hub/company_people
import hub/context.{type Context, Context}
import hub/gateway
import hub/send_support
import hub/support
import hub/team_board/settle
import hub/team_board_support.{type World, World} as board
import people
import person_autonomy.{type Level, ReadOnly, ReversibleOnly, Unlimited}
import storage
import task_assignments
import tasks
import wisp/simulate

fn with_world(run: fn(World) -> Nil) -> Nil {
  use world <- board.with_world
  run(restarted(world))
}

/// Another hub on the same database: nothing of the limits is in its memory.
fn restarted(world: World) -> World {
  let receiver = fn(_) { Ok("delivered") }
  World(
    ..world,
    context: Context(
      ..support.with_sandboxes(support.hub(world.database, None)),
      autonomy: Full,
      send: Some(gateway.Gateway("http://receiver/send", receiver)),
    ),
  )
}

fn limit(world: World, task: Option(String), level: Level) -> Nil {
  let assert Ok(_) = {
    use tx <- storage.transaction(world.database, fn(failure) { failure })
    autonomy_ceiling.set(tx, board: "team/" <> world.team, task:, level:)
  }
  Nil
}

/// A card of the agent whose turn runs.
fn running(world: World) -> #(String, support.Turn) {
  let title = support.fresh("Limited")
  let id = board.added(world, title, "agent")
  let assert #(200, _) = board.act(world, id, "start", board.at(0))
  #(id, board.engine_takes(world, title).0)
}

fn send(world: World, turn: support.Turn, call: String) -> #(Int, String) {
  send_support.send(world.context, turn, call, send_support.arguments)
}

fn limits_of(world: World, id: String) -> #(String, String, String) {
  let shown = board.read(world, id)
  let word = fn(name) {
    case string.contains(shown, "\"" <> name <> "\":null") {
      True -> "none"
      False -> board.text(shown, ["autonomy", name])
    }
  }
  #(word("team"), word("card"), word("effective"))
}

pub fn a_limit_of_the_team_holds_for_work_that_runs_already_test() -> Nil {
  use world <- with_world
  let #(id, turn) = running(world)
  assert send_support.content(send(world, turn, "c1")) == "delivered"
  assert limits_of(world, id) == #("none", "none", "full")
  limit(world, None, ReversibleOnly)
  assert limits_of(world, id) == #("reversible", "none", "reversible")
  assert send(world, turn, "c2") == send_support.waiting
  // What was sent stays sent, and the limit is still there after a restart.
  let world = restarted(world)
  assert send_support.content(send(world, turn, "c1")) == "delivered"
  assert send(world, turn, "c3") == send_support.waiting
  limit(world, None, Unlimited)
  assert send_support.content(send(world, turn, "c4")) == "delivered"
}

pub fn the_strictest_of_the_limits_holds_test() -> Nil {
  use #(installation, team, card, effective) <- list.each([
    #(Full, Unlimited, Unlimited, "full"),
    #(Full, Unlimited, ReversibleOnly, "reversible"),
    #(Full, ReadOnly, ReversibleOnly, "read"),
    #(Full, ReversibleOnly, ReadOnly, "read"),
    #(Read, ReversibleOnly, ReversibleOnly, "read"),
    #(Reversible, Unlimited, ReadOnly, "read"),
    #(Reversible, Unlimited, Unlimited, "reversible"),
  ])
  use world <- with_world
  let world =
    World(..world, context: Context(..world.context, autonomy: installation))
  let #(id, turn) = running(world)
  limit(world, None, team)
  limit(world, Some(id), card)
  assert limits_of(world, id).2 == effective
  let waits = send(world, turn, "c1") == send_support.waiting
  assert waits == { effective != "full" }
}

pub fn stricter_team_and_card_limits_still_hold_at_critical_test() -> Nil {
  use world <- with_world
  let context = Context(..world.context, autonomy: Critical)
  let world = World(..world, context:)
  let #(id, turn) = running(world)
  assert send_support.content(send(world, turn, "c1")) == "delivered"
  limit(world, None, ReversibleOnly)
  assert send(world, turn, "c2") == send_support.waiting
  limit(world, None, Unlimited)
  limit(world, Some(id), ReadOnly)
  assert send(world, turn, "c3") == send_support.waiting
}

pub fn a_limit_of_one_card_leaves_the_others_test() -> Nil {
  use world <- with_world
  let #(limited, turn) = running(world)
  limit(world, Some(limited), ReversibleOnly)
  let #(free, other) = running(world)
  assert send(world, turn, "c1") == send_support.waiting
  assert send_support.content(send(world, other, "c1")) == "delivered"
  board.complete(world, other, "Done")
  settle.pass(world.context)
  assert board.status(world, free) == "done"
}

/// The card was queued to end by itself. The limit came later, and another hub
/// ends the turn.
pub fn queued_work_is_accepted_by_a_person_under_a_new_limit_test() -> Nil {
  use world <- with_world
  let #(id, turn) = running(world)
  assert string.contains(board.read(world, id), "\"review_required\":false")
  limit(world, None, ReversibleOnly)
  assert string.contains(board.read(world, id), "\"review_required\":true")
  board.complete(world, turn, "The answer")
  let world = restarted(world)
  settle.pass(world.context)
  assert board.status(world, id) == "review"
  let assert #(200, _) = board.act(world, id, "accept", board.at(1))
  assert board.status(world, id) == "done"
}

pub fn a_limit_taken_away_in_time_changes_nothing_test() -> Nil {
  use world <- with_world
  let #(id, turn) = running(world)
  limit(world, Some(id), ReadOnly)
  limit(world, Some(id), Unlimited)
  board.complete(world, turn, "The answer")
  settle.pass(world.context)
  assert board.status(world, id) == "done"
}

/// A person who takes the card over is not the agent: nobody accepts their work.
pub fn a_person_who_takes_the_card_over_ends_it_test() -> Nil {
  use world <- with_world
  let #(id, turn) = running(world)
  limit(world, Some(id), ReadOnly)
  assert send(world, turn, "c1") == send_support.waiting
  let assert #(200, _) = board.act(world, id, "stop", board.at(1))
  let assert #(200, _) =
    support.call(world.context, turn, turn.token, "stopped", "stopped", [])
  settle.pass(world.context)
  let assert #(200, _) = board.assign(world, id, world.bo.id, 0)
  let assert #(200, _) = board.act_as(world, world.bo, id, "start", board.at(1))
  let assert #(200, _) =
    board.act_as(world, world.bo, id, "finish", [
      #("result", json.string("By hand")),
      ..board.at(2)
    ])
  assert board.status(world, id) == "done"
}

pub fn new_cards_follow_the_limit_of_the_team_test() -> Nil {
  use world <- with_world
  limit(world, None, ReversibleOnly)
  let path = board.board_path(world.team)
  let assert #(200, checks) = board.get(world, path <> "/checks")
  assert board.text(checks, ["default"]) == "person"
  let assert #(422, _) =
    board.post(world, path, support.fresh("k"), [
      #("title", json.string("Nobody looks")),
      #("body", json.string("Body")),
      #("assignee", json.string("agent")),
      #("check", json.object([#("by", json.string("nobody"))])),
    ])
  Nil
}

type People {
  People(
    context: Context,
    team: String,
    lead: browser.Browser,
    lead_id: String,
    member: browser.Browser,
    outsider: browser.Browser,
  )
}

fn with_people(run: fn(People) -> Nil) -> Nil {
  use database <- support.with_database
  let #(context, _, admin_id) =
    browser.company(support.hub(database, None), "Administrator")
  use <- company_people.appointed(database, admin_id)
  let context = Context(..context, autonomy: Full)
  let #(_, lead, lead_id) = browser.company(context, "Lead")
  let #(_, member, member_id) = browser.company(context, "Member")
  let #(_, outsider, _) = browser.company(context, "Outsider")
  let team = company_people.team_of(database, admin_id, member_id)
  company_people.lead(database, admin_id, team, lead_id)
  run(People(context:, team:, lead:, lead_id:, member:, outsider:))
}

fn put(
  context: Context,
  who: browser.Browser,
  path: String,
  level: json.Json,
) -> #(Int, String) {
  browser.ask(who, Put, path)
  |> browser.with_key(who.form_key)
  |> simulate.json_body(json.object([#("level", level)]))
  |> support.send(context, _)
}

pub fn critical_is_an_installation_limit_but_not_a_scoped_input_test() -> Nil {
  use world <- board.with_world
  let context = Context(..world.context, autonomy: Critical)
  let world = World(..world, context:)
  company_people.lead(
    world.database,
    world.admin,
    world.team,
    people.local_user.id,
  )
  let lead = browser.sign_in(context)
  let id = board.added(world, support.fresh("Critical"), "agent")
  let team = "/api/v1/teams/" <> world.team <> "/autonomy"
  let card = board.board_path(world.team) <> "/" <> id <> "/autonomy"
  let read_team = fn() {
    let assert #(200, body) =
      support.send(context, browser.ask(lead, Get, team))
    body
  }
  let initial = read_team()
  assert board.text(initial, ["installation"]) == "critical"
  assert board.text(initial, ["effective"]) == "critical"
  let scoped = decode.at(["team"], decode.optional(decode.string))
  assert json.parse(initial, scoped) == Ok(None)
  let shown = board.read(world, id)
  assert board.text(shown, ["autonomy", "installation"]) == "critical"
  let asks = decode.at(["autonomy", "asks"], decode.list(decode.string))
  assert json.parse(shown, asks) == Ok(["final", "machine"])

  assert put(context, lead, team, json.string("reversible")) == #(204, "")
  let stricter = read_team()
  assert board.text(stricter, ["team"]) == "reversible"
  assert board.text(stricter, ["effective"]) == "reversible"
  assert limits_of(world, id) == #("reversible", "none", "reversible")
  assert put(context, lead, card, json.string("read")) == #(204, "")
  assert limits_of(world, id) == #("reversible", "read", "read")

  let invalid = #(422, "{\"error\":\"invalid_body\"}")
  assert put(context, lead, team, json.string("critical")) == invalid
  assert put(context, lead, card, json.string("critical")) == invalid
  assert read_team() == stricter
  assert limits_of(world, id) == #("reversible", "read", "read")

  assert put(context, lead, team, json.null()) == #(204, "")
  assert read_team() == initial
  assert limits_of(world, id) == #("none", "read", "read")
  assert put(context, lead, card, json.null()) == #(204, "")
  assert limits_of(world, id) == #("none", "none", "critical")
}

pub fn only_a_lead_changes_the_limit_of_a_team_test() -> Nil {
  use people <- with_people
  let People(context:, team:, lead:, member:, outsider:, ..) = people
  let path = "/api/v1/teams/" <> team <> "/autonomy"
  let read = fn(who) { support.send(context, browser.ask(who, Get, path)) }
  let word = json.string
  let shown = fn(team, effective, may_edit) {
    #(
      200,
      "{\"installation\":\"full\",\"team\":"
        <> team
        <> ",\"effective\":\""
        <> effective
        <> "\",\"asks_critical\":true,\"may_edit\":"
        <> may_edit
        <> "}",
    )
  }
  assert read(member) == shown("null", "full", "false")
  let before = log.mark(context.database)
  assert put(context, member, path, word("read")).0 == 403
  assert put(context, outsider, path, word("read")).0 == 404
  assert read(member) == shown("null", "full", "false")
  assert put(context, lead, path, word("full")).0 == 422
  assert put(context, lead, path, word("reversible")) == #(204, "")
  assert read(lead) == shown("\"reversible\"", "reversible", "true")
  assert read(member) == shown("\"reversible\"", "reversible", "false")
  assert put(context, lead, path, json.null()) == #(204, "")
  assert read(member) == shown("null", "full", "false")
  let entries =
    log.targeting(log.after(context.database, before), "team/" <> team)
    |> list.filter(fn(one) { one.action.name == "autonomy.team_limit_changed" })
  assert list.map(entries, fn(one) { one.action.outcome })
    == [audit.Denied, audit.Done, audit.Done]
  let changes =
    list.filter(entries, fn(one) { one.action.outcome == audit.Done })
  assert list.map(changes, fn(one) { dict.to_list(one.action.facts) })
    == [
      [#("from", audit.Code("full")), #("to", audit.Code("reversible"))],
      [#("from", audit.Code("reversible")), #("to", audit.Code("full"))],
    ]
  assert list.all(changes, fn(one) {
    one.action.actor == audit.Person(people.lead_id)
  })
}

pub fn only_a_lead_lets_the_agent_of_a_team_act_without_a_question_test() -> Nil {
  use people <- with_people
  let People(context:, team:, lead:, member:, outsider:, ..) = people
  let path = "/api/v1/teams/" <> team <> "/autonomy/critical"
  let set = fn(who: browser.Browser, ask) {
    browser.ask(who, Put, path)
    |> browser.with_key(who.form_key)
    |> simulate.json_body(json.object([#("ask", ask)]))
    |> support.send(context, _)
  }
  let asks = fn() {
    autonomy_ceiling.team_asks(context.database, "team/" <> team)
  }
  let before = log.mark(context.database)
  assert set(member, json.bool(False)).0 == 403
  assert set(outsider, json.bool(False)).0 == 404
  assert set(lead, json.string("no")).0 == 422
  assert asks() == Ok(True)
  assert set(lead, json.bool(False)) == #(204, "")
  assert asks() == Ok(False)
  let read =
    support.send(
      context,
      browser.ask(member, Get, "/api/v1/teams/" <> team <> "/autonomy"),
    )
  assert string.contains(read.1, "\"asks_critical\":false")
  assert set(lead, json.bool(True)) == #(204, "")
  assert asks() == Ok(True)
  let entries =
    log.targeting(log.after(context.database, before), "team/" <> team)
    |> list.filter(fn(one) {
      one.action.name == "autonomy.team_question_changed"
    })
  assert list.map(entries, fn(one) { one.action.outcome })
    == [audit.Denied, audit.Done, audit.Done]
}

/// Whoever reads the log of the team sees also the limits of its cards.
pub fn a_limit_of_a_card_is_in_the_log_of_its_board_test() -> Nil {
  use people <- with_people
  let People(context:, team:, member:, ..) = people
  let id = support.fresh("card")
  let board = "team/" <> team
  let assert Ok(_) =
    tasks.create(
      tasks.postgres(context.database),
      board_id: board,
      task_id: id,
      title: "Card",
      body: "Body",
      acceptance: task_assignments.no_review,
      parents: [],
      assignee: None,
    )
  let before = log.mark(context.database)
  let path = "/api/v1/teams/" <> team <> "/board/" <> id <> "/autonomy"
  assert put(context, member, path, json.string("read")) == #(204, "")
  let assert [entry] =
    log.targeting(log.after(context.database, before), "task/" <> id)
  assert dict.get(entry.action.facts, "board") == Ok(audit.Code(board))
}

/// A program or an agent with the token of a person is not their browser.
pub fn a_token_changes_no_limit_test() -> Nil {
  use world <- with_world
  let id = board.added(world, support.fresh("Mine"), "agent")
  limit(world, None, ReversibleOnly)
  limit(world, Some(id), ReadOnly)
  use path <- list.each([
    "/api/v1/teams/" <> world.team <> "/autonomy",
    board.board_path(world.team) <> "/" <> id <> "/autonomy",
  ])
  let request =
    simulate.request(Put, path)
    |> simulate.header("authorization", "Bearer " <> support.access_token)
    |> simulate.json_body(json.object([#("level", json.null())]))
  assert support.send(world.context, request)
    == #(403, "{\"error\":\"browser_only\"}")
  assert limits_of(world, id) == #("reversible", "read", "read")
}
