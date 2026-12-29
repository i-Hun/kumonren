//// The one choice of who checks a result: each option as its settings and as
//// the marker or plan it stands for, what holds without a choice at every
//// level, and what the card says is still missing.

import autonomy_store
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/http
import gleam/json.{type Json}
import gleam/list
import gleam/option
import gleam/string
import hub/agent_support
import hub/api_session_support as browser
import hub/autonomy.{type Autonomy, Full, Read, Reversible}
import hub/context.{type Context, Context}
import hub/delegation_support as turns
import hub/goal_support as goal
import hub/support
import hub/team_board/due
import hub/team_board/settle
import hub/team_board_support.{type World, World} as board
import people
import person_autonomy.{Limited, Yolo}

const evidence = "Test result: all passed."

fn at(world: World, level: Autonomy) -> World {
  World(..world, context: Context(..world.context, autonomy: level))
}

fn check(by: String, settings: List(#(String, Json))) -> #(String, Json) {
  #("check", json.object([#("by", json.string(by)), ..settings]))
}

fn add(
  world: World,
  title: String,
  more: List(#(String, Json)),
) -> #(Int, String) {
  board.post(world, board.board_path(world.team), support.fresh("add"), [
    #("title", json.string(title)),
    #("assignee", json.string("agent")),
    ..more
  ])
}

fn made(world: World, title: String, more: List(#(String, Json))) -> String {
  let assert #(200, card) = add(world, title, more)
  board.text(card, ["task", "id"])
}

fn words(body: String, path: List(String)) -> List(String) {
  let assert Ok(found) =
    json.parse(body, decode.at(path, decode.list(decode.string)))
  found
}

/// Who checks the card and what is missing, as the card shows it.
fn checked(world: World, id: String) -> #(List(String), List(String)) {
  let shown = board.read(world, id)
  #(words(shown, ["check", "by"]), words(shown, ["check", "missing"]))
}

fn work(world: World, id: String, title: String, result: String) -> Nil {
  let assert #(200, _) =
    board.act(world, id, "start", board.at(board.revision(world, id)))
  let #(turn, _) = board.engine_takes(world, title)
  board.complete(world, turn, result)
}

fn published(world: World) -> String {
  let name = support.fresh("checker")
  agent_support.publish(world.database, "company", name, 1, "", "Check it.")
  "company/" <> name
}

fn planned() -> #(String, Json) {
  #(
    "plan",
    json.object([
      #("mode", json.string("goal")),
      #("criterion", json.string("The totals agree.")),
    ]),
  )
}

fn limits() -> List(#(String, Json)) {
  [
    #("checks", json.array(["totals"], json.string)),
    #("max_attempts", json.int(2)),
    #("deadline", json.int(4_000_000_000)),
    #("budget_micro", json.int(500)),
  ]
}

/// The turn of the agent that checks the card, answered with an approval.
fn approves(world: World, id: String, stage: String) -> Nil {
  settle.pass(world.context)
  let #(turn, prompt) = board.engine_takes(world, stage <> " " <> id)
  let assert [_, header, ..] = string.split(prompt, "\n")
  let text = header <> "\nApprove\nPASS totals\nFeedback: correct"
  board.complete(
    world,
    turn,
    json.to_string(json.object([#("text", json.string(text))])),
  )
  settle.pass(world.context)
}

pub fn without_a_choice_the_level_decides_as_before_test() -> Nil {
  use #(level, by, ends) <- list.each([
    #(Full, [], "done"),
    #(Reversible, ["person"], "review"),
    #(Read, ["person"], "review"),
  ])
  use mode <- list.each([Limited, person_autonomy.Full, Yolo])
  use world <- board.with_world
  let world = at(world, level)
  let assert Ok(_) =
    autonomy_store.choose_mode(world.database, people.local_user.id, mode)
  let title = support.fresh("Default")
  let id = made(world, title, [])
  assert checked(world, id) == #(by, ["result", ..by])
  let assert #(200, offered) =
    board.get(world, board.board_path(world.team) <> "/checks")
  assert board.text(offered, ["default"])
    == case by {
      [] -> "nobody"
      _ -> "person"
    }
  work(world, id, title, "The answer")
  assert board.status(world, id) == ends
}

pub fn nobody_and_a_person_are_chosen_at_full_autonomy_test() -> Nil {
  use world <- board.with_world
  let world = at(world, Full)
  let alone = support.fresh("Alone")
  let id = made(world, alone, [check("nobody", [])])
  assert checked(world, id) == #([], ["result"])
  work(world, id, alone, "The answer")
  assert board.status(world, id) == "done"
  assert checked(world, id) == #([], [])

  let seen = support.fresh("Seen")
  let id = made(world, seen, [check("person", [])])
  assert checked(world, id) == #(["person"], ["result", "person"])
  work(world, id, seen, "The answer")
  assert board.status(world, id) == "review"
  assert checked(world, id) == #(["person"], ["person"])
  let assert #(200, _) = board.act(world, id, "accept", board.at(1))
  assert checked(world, id) == #(["person"], [])
}

pub fn a_chosen_person_survives_another_assignee_test() -> Nil {
  use world <- board.with_world
  let world = at(world, Full)
  let title = support.fresh("Handed around")
  let id = made(world, title, [check("person", [])])
  let assert #(200, _) = board.assign(world, id, world.bo.id, 0)
  assert string.contains(board.read(world, id), "\"check\":null")
  let assert #(200, _) = board.assign(world, id, "agent", 1)
  work(world, id, title, "The answer")
  assert board.status(world, id) == "review"
}

pub fn a_person_can_ask_for_evidence_without_a_marker_test() -> Nil {
  use world <- board.with_world
  let world = at(world, Full)
  let title = support.fresh("Proved")
  let id =
    made(world, title, [
      #("body", json.string("Export totals.")),
      check("person", [#("evidence", json.bool(True))]),
    ])
  assert checked(world, id) == #(["person"], ["result", "evidence", "person"])
  let shown = board.read(world, id)
  assert board.text(shown, ["check", "criteria"]) == "Export totals."
  work(world, id, title, "Exported.")
  assert board.status(world, id) == "blocked"
  let assert #(200, _) = board.act(world, id, "unblock", board.at(1))
  work(world, id, title, evidence)
  assert board.status(world, id) == "review"
}

pub fn an_automatic_check_holds_the_card_until_it_passes_test() -> Nil {
  use #(level, after, ends) <- list.each([
    #(Full, [], "done"),
    #(Read, ["person"], "review"),
  ])
  use world <- board.with_world
  let world =
    goal.judged_by(at(world, level), [goal.met()], process.new_subject())
  let title = support.fresh("Judged")
  let id =
    made(world, title, [
      check("automatic", [
        #("criterion", json.string("The totals agree.")),
        #("max_cycles", json.int(3)),
      ]),
    ])
  assert board.text(board.read(world, id), ["plan", "criterion"])
    == "The totals agree."
  assert checked(world, id)
    == #(["automatic", ..after], ["result", "automatic", ..after])
  let assert #(200, _) = board.act(world, id, "start", board.at(0))
  let #(turn, _) = board.engine_takes(world, title)
  goal.finish(world, turn, "The totals agree now.", [])
  goal.pass(world)
  assert board.status(world, id) == ends
  assert checked(world, id).1 == after
}

pub fn another_agent_checks_with_settings_instead_of_json_test() -> Nil {
  use world <- board.with_world
  let world = at(world, Full)
  let agent = published(world)
  use #(setting, stage, by) <- list.each([
    #("reviewer", "Review", ["reviewer"]),
    #("verifier", "Verify", ["verifier"]),
  ])
  let title = support.fresh("Reviewed")
  let id =
    made(world, title, [
      #("body", json.string("Export the totals.")),
      check("agent", [#(setting, json.string(agent)), ..limits()]),
    ])
  assert checked(world, id) == #(by, list.flatten([["result", "evidence"], by]))
  let shown = board.read(world, id)
  assert board.text(shown, ["check", "policy", setting]) == agent
  assert board.text(shown, ["check", "criteria"]) == "Export the totals."
  work(world, id, title, evidence)
  assert checked(world, id) == #(by, by)
  approves(world, id, stage)
  assert board.status(world, id) == "done"
}

pub fn a_change_waits_for_both_agents_in_their_order_test() -> Nil {
  use world <- board.with_world
  let world = at(world, Full)
  let head = string.repeat("a", 40)
  let title = support.fresh("Change")
  let id =
    made(world, title, [
      #("body", json.string("Fix the totals.")),
      check("agent", [
        #("verifier", json.string(published(world))),
        #("reviewer", json.string(published(world))),
        #("repo", json.string("acme/export")),
        #("pull", json.int(42)),
        #("head_sha", json.string(head)),
        ..limits()
      ]),
    ])
  let change = "acme/export#42@" <> head
  assert board.text(board.read(world, id), ["check", "policy", "change"])
    == change
  work(world, id, title, evidence <> "\nChange: " <> change)
  assert checked(world, id).1 == ["verifier", "reviewer"]
  approves(world, id, "Verify")
  assert checked(world, id).1 == ["reviewer"]
  approves(world, id, "Review")
  assert board.status(world, id) == "done"
}

/// Cards made with a marker or a plan say the same and end the same way.
pub fn marked_cards_keep_their_behaviour_and_show_the_choice_test() -> Nil {
  use world <- board.with_world
  let read = at(world, Read)
  let title = support.fresh("Marked")
  let marked = "[evidence-required]\r\nExport totals."
  let id = made(read, title, [#("body", json.string(marked))])
  assert board.text(board.read(read, id), ["task", "body"]) == marked
  assert checked(read, id) == #(["person"], ["result", "evidence", "person"])
  work(read, id, title, evidence)
  assert board.status(read, id) == "review"
  let assert #(422, "{\"error\":\"invalid_evidence_review\"}") =
    add(at(world, Full), "Marked", [#("body", json.string(marked))])

  // Several steps have no option of their own. The card names them all.
  let both =
    made(read, support.fresh("Both"), [
      #("body", json.string(marked)),
      planned(),
    ])
  assert checked(read, both).0 == ["automatic", "person"]

  let full = at(world, Full)
  let title = support.fresh("Policy")
  let line =
    json.object([#("reviewer", json.string(published(world))), ..limits()])
    |> json.to_string
  let body = "[agent-review]\n" <> line <> "\nExport totals."
  let id = made(full, title, [#("body", json.string(body))])
  assert checked(full, id)
    == #(["reviewer"], ["result", "evidence", "reviewer"])
  work(full, id, title, evidence)
  approves(full, id, "Review")
  assert board.status(full, id) == "done"
}

pub fn options_that_are_not_there_say_why_and_are_refused_test() -> Nil {
  use world <- board.with_world
  let refused = #(422, "{\"error\":\"invalid_check\"}")
  let nobody = check("nobody", [])
  assert add(at(world, Read), "No", [nobody]) == refused
  assert add(at(world, Reversible), "No", [nobody]) == refused
  let agent =
    check("agent", [#("reviewer", json.string(published(world))), ..limits()])
  assert add(at(world, Read), "No", [agent]) == refused
  let person = check("person", [])
  let full = at(world, Full)
  // The choice does not mix with what it stands for.
  assert add(full, "No", [person, planned()]) == refused
  let marked = json.string("[evidence-required]\nx")
  assert add(full, "No", [person, #("body", marked)]) == refused
  assert board.post(full, board.board_path(world.team), support.fresh("no"), [
      #("title", json.string("No")),
      #("assignee", json.string(world.bo.id)),
      person,
    ])
    == refused
  let foreign = check("nobody", [#("evidence", json.bool(True))])
  assert add(full, "No", [foreign]) == #(422, "{\"error\":\"invalid_body\"}")
  let reasons = fn(level) {
    let assert #(200, shown) =
      board.get(at(world, level), board.board_path(world.team) <> "/checks")
    let assert Ok(found) =
      json.parse(
        shown,
        decode.at(
          ["options"],
          decode.list({
            use by <- decode.field("by", decode.string)
            use reason <- decode.field("reason", decode.optional(decode.string))
            decode.success(#(by, option.unwrap(reason, "")))
          }),
        ),
      )
    found
  }
  assert reasons(Full)
    == [#("nobody", ""), #("automatic", ""), #("agent", ""), #("person", "")]
  assert reasons(Read)
    == [
      #("nobody", "acceptance_required"),
      #("automatic", ""),
      #("agent", "full_autonomy_required"),
      #("person", ""),
    ]
}

pub fn a_plan_of_cards_takes_the_choice_once_test() -> Nil {
  use world <- board.with_world
  let world = at(world, Full)
  let key = support.fresh("plan")
  let send = fn(by) {
    let card =
      json.object([
        #("title", json.string("Planned")),
        #("assignee", json.string("agent")),
        check(by, []),
      ])
    board.post(world, board.board_path(world.team) <> "/plan", key, [
      #("model", json.string(support.model)),
      #("cards", json.preprocessed_array([card])),
    ])
  }
  let assert #(200, first) = send("person")
  assert string.contains(first, "\"review_required\":true")
  let assert #(200, again) = send("person")
  assert string.contains(again, "\"replayed\":true")
  assert send("nobody").0 == 409
}

pub fn a_personal_card_waits_for_the_person_who_chose_to_check_test() -> Nil {
  use database <- support.with_database
  let hub = support.with_sandboxes(support.hub(database, option.None))
  let context = Context(..hub, autonomy: Full)
  support.drain(context)
  let user = browser.sign_in(context)
  let post = fn(path, fields) { own(context, user, path, fields) }
  let title = support.fresh("Mine")
  let card = fn(choice) {
    [
      #("title", json.string(title)),
      #("assignee", json.string("agent")),
      #("model", json.string(support.model)),
      choice,
    ]
  }
  let goal = check("automatic", [#("criterion", json.string("Totals agree."))])
  assert post("", card(goal)) == #(422, "{\"error\":\"invalid_check\"}")
  let proof = check("person", [#("evidence", json.bool(True))])
  assert post("", card(proof)) == #(422, "{\"error\":\"invalid_check\"}")
  let assert #(200, made) = post("", card(check("person", [])))
  let id = board.text(made, ["task", "id"])
  let act = fn(name, assignee, seen) {
    post("/" <> id <> "/actions", [
      #("action", json.string(name)),
      #("assignee", json.string(assignee)),
      #("assignment", json.int(seen)),
    ])
  }
  // An idea for a while: the choice is still there when the agent gets it.
  let assert #(200, _) = act("assign", "draft", 0)
  let assert #(200, _) = act("assign", "agent", 1)
  due.pass(context)
  let #(turn, _) = turns.take(context, title)
  turns.finish(context, turn, "The answer")
  settle.pass(context)
  let request = browser.ask(user, http.Get, "/api/v1/board/" <> id)
  let assert #(200, shown) = support.send(context, request)
  assert board.text(shown, ["task", "status"]) == "review"
  assert words(shown, ["check", "missing"]) == ["person"]
}

pub fn on_a_personal_board_the_level_decides_as_before_test() -> Nil {
  use database <- support.with_database
  let hub = support.with_sandboxes(support.hub(database, option.None))
  let user = browser.sign_in(hub)
  use #(level, by) <- list.each([
    #(Full, []),
    #(Reversible, ["person"]),
    #(Read, ["person"]),
  ])
  use mode <- list.each([Limited, person_autonomy.Full, Yolo])
  let context = Context(..hub, autonomy: level)
  let assert Ok(_) =
    autonomy_store.choose_mode(database, people.local_user.id, mode)
  let assert #(200, made) =
    own(context, user, "", [
      #("title", json.string("Mine")),
      #("assignee", json.string("agent")),
    ])
  let shown = fn(path) {
    let request = browser.ask(user, http.Get, "/api/v1/board/" <> path)
    let assert #(200, body) = support.send(context, request)
    body
  }
  assert words(shown(board.text(made, ["task", "id"])), ["check", "by"]) == by
  let offered = shown("checks")
  assert string.contains(offered, "\"reason\":\"team_boards_only\"")
  assert board.text(offered, ["default"])
    == case by {
      [] -> "nobody"
      _ -> "person"
    }
}

fn own(
  context: Context,
  user: browser.Browser,
  path: String,
  fields: List(#(String, Json)),
) -> #(Int, String) {
  support.post("/api/v1/board" <> path, "", support.fresh("key"), fields)
  |> browser.with_cookie(user.cookie)
  |> browser.with_key(user.form_key)
  |> support.send(context, _)
}
