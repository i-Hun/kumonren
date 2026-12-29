import gleam/dynamic/decode
import gleam/http
import gleam/json
import gleam/option.{None, Some}
import gleam/string
import hub/api_session_support as browser
import hub/support
import hub/team_board/due
import hub/team_board/settle
import hub/team_board_support as board
import people
import task_assignments
import task_goals
import task_priority
import tasks

const root = "/api/v1/board"

pub fn a_chat_plan_shows_the_agent_not_an_internal_session_identifier_test() -> Nil {
  use world <- board.with_world
  let chat = support.claimed(world.context, support.fresh("plan"))
  let call = fn(action, field) {
    let assert #(200, body) =
      support.call(world.context, chat, chat.token, "tasks", action, [
        #("action", json.string(action)),
        field,
      ])
    board.text(body, ["task", "id"])
  }
  let id = call("add", #("title", json.string("Check the draft")))
  assert call("start", #("task", json.string(id))) == id
  let assert #(200, detail) = board.get(world, root <> "/" <> id)
  let worker = decode.at(["who"], decode.string)
  assert json.parse(detail, decode.at(["attempts"], decode.list(worker)))
    == Ok(["agent"])
  assert call("done", #("task", json.string(id))) == id
  board.complete(world, chat, "Checked")
}

pub fn only_the_owner_can_see_move_or_cancel_a_draft_test() -> Nil {
  use world <- board.with_world
  let #(context, session, _) = browser.company(world.context, "Other")
  let draft = [
    #("title", json.string("Private idea")),
    #("assignee", json.string("draft")),
  ]
  let add = fn() {
    let assert #(200, answer) =
      board.post(world, root, support.fresh("k"), draft)
    board.text(answer, ["task", "id"])
  }
  let id = add()
  let url = root <> "/" <> id
  let move = [
    #("anchor", json.string(add())),
    #("side", json.string("after")),
    #("column", json.string("draft")),
  ]
  let key = support.fresh("move")
  assert board.post(world, url <> "/order", key, move).0 == 200
  assert board.post(world, url <> "/order", key, move)
    == #(200, "{\"replayed\":true}")
  let assert #(200, other) =
    support.send(context, browser.ask(session, http.Get, root))
  assert !string.contains(other, id)
  assert support.send(context, browser.ask(session, http.Get, url)).0 == 404
  let cancel = [#("action", json.string("cancel"))]
  let change = fn(path, fields) {
    support.post(url <> path, "", "change", fields)
    |> browser.with_cookie(session.cookie)
    |> browser.with_key(session.form_key)
    |> support.send(context, _)
  }
  assert change("/actions", cancel).0 == 404
  assert change("/order", move).0 == 404
  let assert #(200, own) = board.get(world, url)
  assert board.text(own, ["task", "assignee"]) == "draft"
  assert board.post(world, url <> "/actions", "cancel", cancel).0 == 200
}

pub fn a_linked_card_stays_waiting_until_its_owner_unlinks_it_test() -> Nil {
  use world <- board.with_world
  let add = fn(fields) {
    board.post(world, root, support.fresh("task"), [
      #("title", json.string("Next")),
      #("assignee", json.string(people.local_user.id)),
      ..fields
    ])
  }
  let assert #(200, parent) = add([])
  let id = board.text(parent, ["task", "id"])
  let links = [#("waits_for", json.array([id], json.string))]
  let assert #(200, child) = add(links)
  assert board.text(child, ["task", "status"]) == "todo"
  let url = root <> "/" <> board.text(child, ["task", "id"]) <> "/actions"
  let change = fn(action) {
    board.post(world, url, support.fresh("change"), [
      #("action", json.string(action)),
      ..links
    ])
  }
  let assert #(200, ready) = change("unlink")
  assert board.text(ready, ["task", "status"]) == "ready"
  let assert #(200, again) = change("link")
  assert board.text(again, ["task", "status"]) == "todo"
}

pub fn personal_creation_cannot_opt_in_to_team_planning_or_review_test() -> Nil {
  use world <- board.with_world
  let add = fn(field) {
    board.post(world, root, support.fresh("task"), [
      #("title", json.string("Private")),
      #("assignee", json.string("agent")),
      field,
    ])
  }
  assert add(#("body", json.string("[agent-review]\n{}")))
    == #(422, "{\"error\":\"invalid_agent_review\"}")
  assert add(#("body", json.string("[evidence-required]"))).0 == 422
  assert add(#("body", json.string("[evidence-required]\r\nCheck totals"))).0
    == 422
  assert add(#("plan", json.object([#("mode", json.string("classic"))])))
    == #(422, "{\"error\":\"invalid_plan\"}")
}

pub fn personal_edits_can_remove_but_not_add_team_review_directives_test() -> Nil {
  use world <- board.with_world
  let id = support.fresh("plan")
  let assert Ok(_) =
    tasks.create(
      world.context.tasks,
      "person/" <> people.local_user.id,
      id,
      "Draft",
      "[evidence-required]",
      task_assignments.no_review,
      [],
      None,
    )
  let edit = fn(text) {
    board.post(world, root <> "/" <> id <> "/edit", support.fresh("edit"), [
      #("title", json.string("Draft")),
      #("body", json.string(text)),
    ])
  }
  assert edit("ordinary text").0 == 200
  assert edit("[agent-review]\n{}").0 == 422
  assert edit("[evidence-required]\nCheck totals").0 == 422
  let assert #(200, detail) = board.get(world, root <> "/" <> id)
  assert board.text(detail, ["task", "body"]) == "ordinary text"
}

pub fn old_personal_plan_text_does_not_prevent_dispatch_or_completion_test() -> Nil {
  use world <- board.with_world
  let id = support.fresh("plan")
  let owner = "person/" <> people.local_user.id
  let assert Ok(_) =
    tasks.create_card(
      world.context.tasks,
      owner,
      id,
      id,
      "[evidence-required]",
      task_assignments.no_review,
      [],
      None,
      None,
      Some(world.context.model),
      task_priority.normal,
    )
  let assert #(200, _) =
    board.post(world, root <> "/" <> id <> "/actions", "assign", [
      #("action", json.string("assign")),
      #("assignment", json.int(0)),
      #("assignee", json.string("agent")),
      #("model", json.string(world.context.model)),
    ])
  due.pass(world.context)
  let assert Ok(running) = tasks.get(world.context.tasks, owner, id)
  assert running.status == tasks.Running
  let #(turn, _) = board.engine_takes(world, id)
  board.complete(world, turn, "Totals checked")
  settle.pass(world.context)
  let assert Ok(finished) = tasks.get(world.context.tasks, owner, id)
  assert finished.status == tasks.Review
  assert finished.body == "[evidence-required]"
}

pub fn a_person_takes_a_draft_and_a_retry_does_not_reassign_it_test() -> Nil {
  use world <- board.with_world
  let key = support.fresh("idea")
  let card = fn(who) {
    board.post(world, root, key, [
      #("title", json.string("Write")),
      #("assignee", json.string(who)),
    ])
  }
  assert card(world.bo.id).0 == 422
  let assert #(200, made) = card("draft")
  let url = root <> "/" <> board.text(made, ["task", "id"]) <> "/actions"
  let act = fn(action, revision, fields) {
    board.post(world, url, support.fresh("act"), [
      #("action", json.string(action)),
      #("revision", json.int(revision)),
      ..fields
    ])
  }
  assert act("start", 0, []).0 == 403
  assert act("assign", 0, [
      #("assignment", json.int(0)),
      #("assignee", json.string(people.local_user.id)),
    ]).0
    == 200
  let assert #(200, repeat) = card("draft")
  assert board.text(repeat, ["task", "assignee"]) == people.local_user.id
  assert card("agent").0 == 409
  assert act("start", 0, []).0 == 200
  let assert #(200, finished) =
    act("finish", 1, [#("result", json.string("Done"))])
  assert board.text(finished, ["task", "status"]) == "done"
}

pub fn reassigning_to_the_agent_and_stopping_keep_the_wait_of_a_card_test() -> Nil {
  use world <- board.with_world
  let assert #(200, made) =
    board.post(world, root, support.fresh("k"), [
      #("title", json.string("Later")),
      #("assignee", json.string("agent")),
      #("start_at", json.int(4_000_000_000)),
    ])
  let id = board.text(made, ["task", "id"])
  let wait = fn() {
    let goals = task_goals.postgres(world.database)
    let assert Ok(plan) = task_goals.plan(goals, id)
    plan.start
  }
  let kept = wait()
  assert kept != None
  let act = fn(fields) {
    let url = root <> "/" <> id <> "/actions"
    assert board.post(world, url, support.fresh("act"), fields).0 == 200
    assert wait() == kept
  }
  act([
    #("action", json.string("assign")),
    #("assignee", json.string("agent")),
    #("assignment", json.int(0)),
  ])
  act([#("action", json.string("stop")), #("revision", json.int(0))])
}
