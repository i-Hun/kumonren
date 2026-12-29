//// A real browser and the token holder share a card, not their identity.

import audit
import gleam/dynamic/decode
import gleam/http.{Get, Post}
import gleam/json.{type Json}
import gleam/option.{None, Some}
import gleam/string
import hub/api_session_support as session
import hub/context.{Context}
import hub/openapi.{Array, Flag, Integer, Text} as doc
import hub/support
import hub/team_board/planning
import hub/team_board/shared
import hub/team_board_support.{type World, World} as board
import people
import rights
import task_assignments
import tasks
import wisp/simulate

fn path(world: World, task: String) -> String {
  board.board_path(world.team) <> "/" <> task
}

fn add(text: String) -> List(#(String, Json)) {
  [#("action", json.string("add")), #("text", json.string(text))]
}

fn edit(body: String) -> List(#(String, Json)) {
  [#("title", json.string("Check totals")), #("body", json.string(body))]
}

pub fn only_members_see_and_write_and_only_the_author_changes_a_comment_test() -> Nil {
  use world <- board.with_world
  let id = board.added(world, "Totals", "agent")
  let card = path(world, id)
  let url = card <> "/comments"
  let text = "Look at <sales> & costs.\nEven negative ones."
  let assert #(200, _) = board.post(world, url, "first", add(text))
  let #(context, browser, person) = session.company(world.context, "Reviewer")
  let see = fn() { support.send(context, session.ask(browser, Get, card)) }
  let post = fn(url, key, fields) {
    session.ask(browser, Post, url)
    |> session.with_key(browser.form_key)
    |> simulate.header("idempotency-key", key)
    |> simulate.json_body(json.object(fields))
    |> support.send(context, _)
  }
  let absent = #(404, "{\"error\":\"unknown_session\"}")
  assert see() == absent
  assert post(url, "first", add("secret")) == absent
  assert post(card <> "/edit", "edit", edit("secret")) == absent
  let assert Ok(_) =
    rights.change_role(
      rights.postgres(world.database),
      scope: "team/" <> world.team,
      member: person,
      role: Some(rights.Member),
      seen: 0,
      person: world.admin,
    )
  let assert #(200, other) = see()
  let assert Array([first]) = doc.at(doc.parse(other), ["comments"])
  assert doc.at(first, ["text"]) == Text(text)
  assert doc.at(first, ["author"]) == Text(people.local_user.id)
  assert doc.at(first, ["kind"]) == Text("person")
  assert doc.at(first, ["can_edit"]) == Flag(False)
  assert doc.at(first, ["can_answer"]) == Flag(False)
  assert doc.at(first, ["read"]) == Flag(False)
  let assert Text(time) = doc.at(first, ["created_at"])
  assert string.contains(time, "T")
  let assert Text(comment) = doc.at(first, ["id"])
  let change = [
    #("id", json.string(comment)),
    #("action", json.string("edit")),
    #("text", json.string("Revised")),
  ]
  let delete = [
    #("id", json.string(comment)),
    #("action", json.string("delete")),
  ]
  assert post(url, "edit", change).0 == 409
  assert post(url, "delete", delete).0 == 409
  assert post(url, "first", add("Second")).0 == 200
  assert board.post(world, url, "edit", change).0 == 200
  let shown = doc.parse(board.read(world, id))
  let assert Array([own, second]) = doc.at(shown, ["comments"])
  assert doc.at(own, ["can_edit"]) == Flag(True)
  assert doc.at(own, ["edited"]) == Flag(True)
  assert doc.at(own, ["text"]) == Text("Revised")
  assert doc.at(second, ["author"]) == Text(person)
  assert doc.at(shown, ["task", "comment_count"]) == Integer(2)
  assert board.post(world, url, "delete", delete).0 == 200
  let assert #(200, listed) = board.get(world, board.board_path(world.team))
  let assert Array([task]) = doc.at(doc.parse(listed), ["tasks"])
  assert doc.at(task, ["comment_count"]) == Integer(1)
  assert doc.at(doc.parse(board.read(world, id)), ["comments"])
    == Array([second])
}

pub fn moving_and_editing_a_card_keeps_its_discussion_and_review_rule_test() -> Nil {
  use world <- board.with_world
  let anchor = board.added(world, "First", world.bo.id)
  let id = board.added(world, "Totals", "agent")
  let card = path(world, id)
  let note = add("Include refunds")
  let assert #(200, _) = board.post(world, card <> "/comments", "one", note)
  let move = [
    #("column", json.string("todo")),
    #("anchor", json.string(anchor)),
    #("side", json.string("before")),
  ]
  let assert #(200, _) = board.post(world, card <> "/order", "one", move)
  let assert #(200, _) =
    board.post(world, card <> "/edit", "edit", edit("Revised"))
  let assert #(200, _) = board.post(world, card <> "/comments", "one", note)
  let assert #(200, listed) = board.get(world, board.board_path(world.team))
  let assert Array([first, second]) = doc.at(doc.parse(listed), ["tasks"])
  assert doc.at(first, ["id"]) == Text(id)
  assert doc.at(first, ["title"]) == Text("Check totals")
  assert doc.at(first, ["review_required"]) == Flag(True)
  assert doc.at(first, ["comment_count"]) == Integer(1)
  assert doc.at(second, ["id"]) == Text(anchor)
  assert doc.at(second, ["comment_count"]) == Integer(0)
  let shown = doc.parse(board.read(world, id))
  assert doc.at(shown, ["task", "review_required"]) == Flag(True)
  assert doc.at(shown, ["task", "comment_count"]) == Integer(1)
  assert doc.at(shown, ["can_edit"]) == Flag(True)
  let assert Array([comment]) = doc.at(shown, ["comments"])
  assert doc.at(comment, ["text"]) == Text("Include refunds")
}

pub fn a_person_cannot_supply_an_author_or_choose_a_comment_id_test() -> Nil {
  use world <- board.with_world
  let id = board.added(world, "Totals", "agent")
  let url = path(world, id) <> "/comments"
  let forged = fn(field, value) {
    board.post(world, url, "first", [#(field, json.string(value)), ..add("No")])
  }
  assert forged("author", world.bo.id).0 == 422
  assert forged("kind", "agent").0 == 422
  assert forged("id", "chosen").0 == 422
  assert doc.at(doc.parse(board.read(world, id)), ["comments"]) == Array([])
}

pub fn a_personal_thread_is_visible_only_on_its_owners_board_test() -> Nil {
  use world <- board.with_world
  let id = support.fresh("private")
  let assert Ok(tasks.Applied) =
    tasks.create(
      world.context.tasks,
      board_id: "person/" <> people.local_user.id,
      task_id: id,
      title: "Private",
      body: "",
      acceptance: task_assignments.no_review,
      parents: [],
      assignee: None,
    )
  let url = "/api/v1/board/" <> id <> "/comments"
  assert board.post(world, url, "first", add("Private note")).0 == 200
  let assert #(200, body) = board.get(world, url)
  let assert Array([note]) = doc.at(doc.parse(body), ["comments"])
  assert doc.at(note, ["text"]) == Text("Private note")
  let #(context, browser, _) = session.company(world.context, "Visitor")
  let absent = #(404, "{\"error\":\"unknown_task\"}")
  assert support.send(context, session.ask(browser, Get, url)) == absent
  let request =
    session.ask(browser, Post, url)
    |> session.with_key(browser.form_key)
    |> simulate.header("idempotency-key", "other")
    |> simulate.json_body(json.object(add("Not mine")))
  assert support.send(context, request) == absent
  assert board.get(world, path(world, id)) == absent
  assert board.post(world, path(world, id) <> "/comments", "other", add("No"))
    == absent
}

pub fn editing_cannot_take_evidence_out_of_review_test() -> Nil {
  use world <- board.with_world
  let id = board.added(world, "Totals", "agent")
  let url = path(world, id) <> "/edit"
  let change = fn(body) {
    board.post(world, url, support.fresh("k"), edit(body))
  }
  let required = "[evidence-required]\r\nInclude every order."
  assert change(required).0 == 200
  assert change("No evidence needed").0 == 422
  assert change("[evidence-required]\n  ").0 == 422
  let shown = board.read(world, id)
  assert board.text(shown, ["task", "title"]) == "Check totals"
  assert board.text(shown, ["task", "body"]) == required
  assert doc.at(doc.parse(shown), ["can_edit"]) == Flag(True)
  let other = board.added(world, "Human", people.local_user.id)
  let url = path(world, other) <> "/edit"
  assert board.post(world, url, "mark", edit(required)).0 == 422
  assert board.act(world, other, "start", board.at(0)).0 == 200
  assert board.act(world, other, "release", board.at(1)).0 == 200
  let assert Ok(False) =
    json.parse(board.read(world, other), decode.at(["can_edit"], decode.bool))
  assert board.post(world, url, "late", edit("Too late")).0 == 409
}

pub fn an_assignment_cannot_race_an_edit_into_skipping_review_test() -> Nil {
  use world <- board.with_world
  let id = board.added(world, "Totals", "agent")
  // The other member edits after the assignment has read the body, before
  // it has finished checking the new assignee.
  let may_use = fn(person, scope) {
    case person == world.bo.id {
      True -> {
        let url = path(world, id) <> "/edit"
        let required = "[evidence-required]\nKeep proof."
        let assert #(200, _) = board.post(world, url, "mark", edit(required))
        Nil
      }
      False -> Nil
    }
    world.context.conversations.may_use(person, scope)
  }
  let conversations =
    context.Conversations(..world.context.conversations, may_use:)
  let racing = World(..world, context: Context(..world.context, conversations:))
  assert board.assign(racing, id, world.bo.id, 0).0 == 409
  assert board.text(board.read(world, id), ["task", "assignee"]) == "agent"
}

pub fn a_stale_plan_cannot_remove_the_criterion_of_a_new_body_test() -> Nil {
  use world <- board.with_world
  let id = board.added(world, "Totals", "agent")
  let plan =
    json.object([
      #("mode", json.string("goal")),
      #("criterion", json.string("Keep proof.")),
    ])
  let assert #(200, _) =
    board.act(world, id, "plan", [#("plan", plan), ..board.at(0)])
  let team =
    shared.new(world.context, world.team, audit.Person(people.local_user.id))
  let assert Ok(before) = shared.get(team, id)
  let url = path(world, id) <> "/edit"
  let assert #(200, _) =
    board.post(world, url, "mark", edit("[evidence-required]"))
  assert planning.plan(team, before, 0, Some(None))
    == Error(shared.Refused(tasks.NotAllowed))
  assert board.text(board.read(world, id), ["plan", "mode"]) == "goal"
}

pub fn an_edit_cancels_a_start_and_a_stale_schedule_cannot_restore_it_test() -> Nil {
  use world <- board.with_world
  let id = board.added(world, "Totals", "agent")
  let person = people.local_user.id
  let team = shared.new(world.context, world.team, audit.Person(person))
  let assert Ok(before) = shared.get(team, id)
  let time = Some(2_000_000_000)
  let assert Ok(tasks.Applied) =
    planning.schedule(team, person, before, 0, time)
  let url = path(world, id) <> "/edit"
  let assert #(200, _) = board.post(world, url, "edit", edit("Revised"))
  assert planning.schedule(team, person, before, 0, time)
    == Error(shared.Refused(tasks.NotAllowed))
  assert doc.at(doc.parse(board.read(world, id)), ["plan", "start_at"])
    == doc.Null
}
