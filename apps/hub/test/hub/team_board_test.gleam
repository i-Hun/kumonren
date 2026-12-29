//// The board of a team: who a task is for, that a person accepts the result of
//// an agent, one revision at a time, and who sees the board.

import audit
import gleam/dynamic/decode
import gleam/http
import gleam/json
import gleam/list
import gleam/option
import gleam/string
import hub/action_log_support as log
import hub/api_session_support
import hub/company_people
import hub/context.{Context}
import hub/gateway
import hub/previous_result
import hub/send_support
import hub/support
import hub/team_board
import hub/team_board_support.{type World, World} as board
import people
import sessions
import tasks

pub fn a_task_is_for_a_member_or_the_agent_test() -> Nil {
  use world <- board.with_world
  let body = [
    #("title", json.string("Plan")),
    #("assignee", json.string("agent")),
  ]
  let url = board.board_path(world.team)
  let assert #(200, first) = board.post(world, url, "create-1", body)
  let id = board.text(first, ["task", "id"])
  assert board.text(first, ["task", "assignee"]) == "agent"
  let assert #(200, again) = board.post(world, url, "create-1", body)
  assert board.text(again, ["task", "id"]) == id
  assert string.contains(again, "\"replayed\":true")
  let assert #(200, moved) = board.assign(world, id, world.bo.id, 0)
  assert board.text(moved, ["task", "assignee"]) == world.bo.id
  // The repeat of the create still finds its task.
  let assert #(200, repeated) = board.post(world, url, "create-1", body)
  assert board.text(repeated, ["task", "id"]) == id
  assert board.post(world, url, "create-1", [#("title", json.string("Other"))])
    == #(409, "{\"error\":\"idempotency_key_reused\"}")
  let stranger = company_people.someone(world.database, "Stranger").id
  let refused = #(422, "{\"error\":\"invalid_assignee\"}")
  assert board.create(world, "No", stranger) == refused
  assert board.assign(world, id, stranger, 1) == refused
  let assert #(200, listed) = board.get(world, url)
  assert string.contains(listed, id)
}

pub fn a_late_assignment_never_undoes_a_newer_one_test() -> Nil {
  use world <- board.with_world
  let id = board.added(world, "Whose", "agent")
  let assert #(200, first) = board.assign(world, id, world.bo.id, 0)
  assert string.contains(first, "\"assignment\":1")
  let assert #(200, second) = board.assign(world, id, "agent", 1)
  assert string.contains(second, "\"assignment\":2")
  // The first call comes again.
  assert board.assign(world, id, world.bo.id, 0)
    == #(409, "{\"error\":\"not_allowed\"}")
  assert board.text(board.read(world, id), ["task", "assignee"]) == "agent"
  assert board.act(world, id, "assign", [
      #("assignee", json.string(world.bo.id)),
    ])
    == #(422, "{\"error\":\"invalid_assignment\"}")
}

pub fn a_stale_start_never_launches_the_agent_instead_of_a_person_test() -> Nil {
  use world <- board.with_world
  let id = board.added(world, "Mine", people.local_user.id)
  let assert #(200, _) = board.assign(world, id, "agent", 0)
  let start = fn(assignment) {
    board.act(world, id, "start", [
      #("assignment", json.int(assignment)),
      ..board.at(0)
    ])
  }
  assert start(0) == #(409, "{\"error\":\"not_allowed\"}")
  assert board.act(world, id, "start", [
      #("assignment", json.null()),
      ..board.at(0)
    ])
    == #(422, "{\"error\":\"invalid_body\"}")
  let shown = board.read(world, id)
  assert board.text(shown, ["task", "status"]) == "ready"
  assert string.contains(shown, "\"attempts\":[]")
  assert string.contains(shown, "\"run\":null")
  let assert #(200, started) = start(1)
  assert board.text(started, ["task", "status"]) == "running"
}

pub fn a_stale_start_does_not_settle_the_current_turn_test() -> Nil {
  use world <- board.with_world
  let title = support.fresh("Handed over")
  let id = board.added(world, title, people.local_user.id)
  let assert #(200, _) = board.assign(world, id, "agent", 0)
  let assert #(200, _) = board.act(world, id, "start", board.at(0))
  let #(turn, _) = board.engine_takes(world, title)
  board.complete(world, turn, "Done")
  assert board.act(world, id, "start", [
      #("assignment", json.int(0)),
      ..board.at(0)
    ])
    == #(409, "{\"error\":\"not_allowed\"}")
  let assert Ok(task) =
    tasks.get(world.context.tasks, board_id: "team/" <> world.team, task_id: id)
  assert task.status == tasks.Running
}

pub fn a_blank_title_is_refused_test() -> Nil {
  use world <- board.with_world
  let refused = #(422, "{\"error\":\"invalid_title\"}")
  assert board.create(world, " \n\t ", "agent") == refused
  assert board.create(world, "", "agent") == refused
}

pub fn a_task_given_to_the_agent_needs_acceptance_test() -> Nil {
  use world <- board.with_world
  let title = support.fresh("Handed over")
  let id = board.added(world, title, world.bo.id)
  let assert #(200, _) = board.assign(world, id, "agent", 0)
  let assert #(200, _) = board.act(world, id, "start", board.at(0))
  let #(turn, _) = board.engine_takes(world, title)
  board.complete(world, turn, "The answer")
  assert board.status(world, id) == "review"
}

pub fn a_done_task_is_not_cancelled_test() -> Nil {
  use world <- board.with_world
  let parent = board.added(world, "Done", world.bo.id)
  let child = board.added(world, "Next", "agent")
  let waits = [#("waits_for", json.array([parent], json.string))]
  let assert #(200, _) = board.act(world, child, "link", waits)
  let assert #(200, _) =
    board.act_as(world, world.bo, parent, "start", board.at(0))
  let assert #(200, _) =
    board.act_as(world, world.bo, parent, "finish", board.at(1))
  assert board.act(world, parent, "cancel", [])
    == #(409, "{\"error\":\"not_allowed\"}")
  assert waits_for(world, child) == [parent]
}

pub fn a_link_to_an_unknown_task_links_nothing_test() -> Nil {
  use world <- board.with_world
  let known = board.added(world, "Known", "agent")
  let child = board.added(world, "Child", "agent")
  let both = [#("waits_for", json.array([known, "none"], json.string))]
  assert board.act(world, child, "link", both)
    == #(404, "{\"error\":\"unknown_task\"}")
  assert waits_for(world, child) == []
  let bad = [#("waits_for", json.array([known, "a b"], json.string))]
  assert board.act(world, child, "link", bad)
    == #(422, "{\"error\":\"invalid_parent_id\"}")
}

fn waits_for(world: World, task: String) -> List(String) {
  let assert Ok(ids) =
    json.parse(
      board.read(world, task),
      decode.at(["task", "waits_for"], decode.list(decode.string)),
    )
  ids
}

pub fn only_a_person_closes_the_task_of_the_agent_test() -> Nil {
  use world <- board.with_world
  let title = support.fresh("Report")
  let id = board.added(world, title, "agent")
  let assert #(200, started) = board.act(world, id, "start", board.at(0))
  assert board.text(started, ["task", "status"]) == "running"
  let #(turn, question) = board.engine_takes(world, title)
  assert string.contains(question, "Body of " <> title)
  // The agent has no board: its turn can close nothing.
  assert support.call(world.context, turn, turn.token, "tasks", "k1", [
      #("action", json.string("done")),
      #("task", json.string(id)),
    ])
    == #(403, "{\"error\":\"tool_denied\"}")
  assert board.act(world, id, "finish", board.at(1))
    == #(403, "{\"error\":\"not_assignee\"}")
  assert board.act(world, id, "accept", board.at(1))
    == #(409, "{\"error\":\"not_allowed\"}")
  board.complete(world, turn, "The answer")
  let shown = board.read(world, id)
  assert board.text(shown, ["task", "status"]) == "review"
  assert board.text(shown, ["run", "state"]) == "done"
  assert board.text(shown, ["run", "turn_id"]) == turn.id
  assert board.text(shown, ["run", "started_by"]) == people.local_user.id
  assert string.contains(shown, "\"result\":\"The answer\"")
  assert !string.contains(shown, "private")
  let before = log.mark(world.database)
  let assert #(200, accepted) =
    board.act_as(world, world.bo, id, "accept", board.at(1))
  assert board.text(accepted, ["task", "status"]) == "done"
  assert log.who(log.targeting(log.after(world.database, before), "task/" <> id))
    != []
  assert list.any(log.who(log.after(world.database, before)), fn(entry) {
    entry.1 == audit.Person(world.bo.id)
  })
}

pub fn acceptance_is_about_one_revision_test() -> Nil {
  use world <- board.with_world
  let title = support.fresh("Summary")
  let id = board.added(world, title, "agent")
  let assert #(200, started) = board.act(world, id, "start", board.at(0))
  let assert #(200, repeat) = board.act(world, id, "start", board.at(0))
  assert string.contains(started, "\"replayed\":false")
  assert string.contains(repeat, "\"replayed\":true")
  assert board.act_as(world, world.bo, id, "start", board.at(0))
    == #(409, "{\"error\":\"stale_claim\"}")
  let name = board.text(board.read(world, id), ["run", "conversation"])
  let assert [_] = board.turns(world, people.local_user.id, name)
  let #(turn, _) = board.engine_takes(world, title)
  board.complete(world, turn, "First result")
  let assert #(200, _) =
    board.act(world, id, "send_back", [
      #("note", json.string("Add the totals")),
      ..board.at(1)
    ])
  assert board.status(world, id) == "ready"
  assert board.act(world, id, "accept", board.at(1))
    == #(409, "{\"error\":\"not_allowed\"}")
  let assert #(200, _) = board.act(world, id, "start", board.at(1))
  let #(second, question) = board.engine_takes(world, title)
  assert string.contains(question, "Add the totals")
  assert string.contains(question, "First result")
  let by_people = previous_result.by_people(question)
  assert string.contains(by_people, "Add the totals")
  assert !string.contains(by_people, "First result")
  assert board.act(world, id, "accept", board.at(1))
    == #(409, "{\"error\":\"stale_claim\"}")
  board.complete(world, second, "Second result")
  assert board.revision(world, id) == 2
  let assert #(200, accepted) = board.act(world, id, "accept", board.at(2))
  assert string.contains(accepted, "\"replayed\":false")
  let assert #(200, again) = board.act(world, id, "accept", board.at(2))
  assert string.contains(again, "\"replayed\":true")
}

pub fn approving_a_tool_call_accepts_nothing_test() -> Nil {
  use world <- board.with_world
  let context =
    Context(
      ..world.context,
      send: option.Some(
        gateway.Gateway("http://receiver/send", fn(_) { Ok("delivered") }),
      ),
      approval_seconds: 600,
    )
  let world = World(..world, context:)
  let title = support.fresh("Send")
  let id = board.added(world, title, "agent")
  let assert #(200, _) = board.act(world, id, "start", board.at(0))
  let #(turn, _) = board.engine_takes(world, title)
  let assert #(200, "{\"state\":\"waiting\"}") =
    send_support.send(context, turn, "c1", send_support.arguments)
  let assert #(200, _) = send_support.wait(context, turn)
  assert board.status(world, id) == "running"
  assert board.act(world, id, "accept", board.at(1))
    == #(409, "{\"error\":\"not_allowed\"}")
  let name = board.text(board.read(world, id), ["run", "conversation"])
  let session = "/api/v1/teams/" <> world.team <> "/sessions/" <> name
  let assert #(200, conversation) = board.get(world, session)
  let #(card, digest) = card(conversation)
  let assert #(200, _) =
    board.post(
      world,
      session <> "/turns/" <> turn.id <> "/approvals/" <> card,
      "approve",
      [
        #("decision", json.string("approve")),
        #("action_digest", json.string(digest)),
      ],
    )
  assert board.status(world, id) == "running"
  assert board.act(world, id, "accept", board.at(1))
    == #(409, "{\"error\":\"not_allowed\"}")
}

fn card(conversation: String) -> #(String, String) {
  let approval = {
    use id <- decode.subfield(["turn", "approval", "id"], decode.string)
    use digest <- decode.subfield(
      ["turn", "approval", "action_digest"],
      decode.string,
    )
    decode.success(#(id, digest))
  }
  let assert Ok([found]) =
    json.parse(conversation, decode.at(["messages"], decode.list(approval)))
  found
}

pub fn only_the_assignee_does_the_task_of_a_person_test() -> Nil {
  use world <- board.with_world
  let id = board.added(world, "Call the bank", world.bo.id)
  let refused = #(403, "{\"error\":\"not_assignee\"}")
  assert board.act(world, id, "start", board.at(0)) == refused
  let assert #(200, _) = board.act_as(world, world.bo, id, "start", board.at(0))
  assert board.act(world, id, "finish", board.at(1)) == refused
  let result = [#("result", json.string("Called")), ..board.at(1)]
  let assert #(200, done) = board.act_as(world, world.bo, id, "finish", result)
  assert board.text(done, ["task", "status"]) == "done"
  let assert #(200, again) = board.act_as(world, world.bo, id, "finish", result)
  assert string.contains(again, "\"replayed\":true")
  assert string.contains(board.read(world, id), "\"result\":\"Called\"")
}

pub fn the_board_is_for_members_only_test() -> Nil {
  use world <- board.with_world
  let id = board.added(world, "Secret plan", "agent")
  let unknown = #(404, "{\"error\":\"unknown_session\"}")
  let other =
    company_people.team_of(
      world.database,
      world.admin,
      company_people.someone(world.database, "Cy").id,
    )
  assert board.get(world, board.board_path(other)) == unknown
  assert board.get(world, board.board_path("no-such-team")) == unknown
  assert board.get(world, board.board_path(other) <> "/" <> id) == unknown
  assert board.create(World(..world, team: other), "x", "agent") == unknown
  assert board.act(World(..world, team: other), id, "cancel", []) == unknown
  let admin =
    people.Person(id: world.admin, issuer: "i", subject: "s", name: "A")
  assert board.answer(team_board.list(world.context, admin, world.team))
    == unknown
  board.leave(world, world.bo.id)
  let before = log.mark(world.database)
  assert board.answer(team_board.list(world.context, world.bo, world.team))
    == unknown
  assert board.answer(team_board.read(world.context, world.bo, world.team, id))
    == unknown
  assert board.act_as(world, world.bo, id, "cancel", []) == unknown
  assert list.any(log.who(log.after(world.database, before)), fn(entry) {
    entry.3 == audit.Denied
  })
  assert board.status(world, id) == "ready"
}

pub fn a_run_is_settled_after_its_starter_left_test() -> Nil {
  use world <- board.with_world
  let title = support.fresh("Orphan")
  let id = board.added(world, title, "agent")
  let assert #(200, _) = board.act_as(world, world.bo, id, "start", board.at(0))
  let #(turn, _) = board.engine_takes(world, title)
  board.leave(world, world.bo.id)
  board.complete(world, turn, "Done anyway")
  assert board.status(world, id) == "review"
  let assert [sessions.Turn(state: sessions.Done(..), ..)] =
    board.turns(
      world,
      world.bo.id,
      board.text(board.read(world, id), ["run", "conversation"]),
    )
  Nil
}

pub fn a_browser_changes_the_board_only_with_its_form_key_test() -> Nil {
  use world <- board.with_world
  let browser = api_session_support.sign_in(world.context)
  let ask = fn(url, fields) {
    support.post(url, "", support.fresh("k"), fields)
    |> api_session_support.with_cookie(browser.cookie)
  }
  let send = fn(request) { support.send(world.context, request) }
  let with_key = api_session_support.with_key(_, browser.form_key)
  let refused = #(403, "{\"error\":\"invalid_form_key\"}")
  let url = board.board_path(world.team)
  let add = ask(url, [#("title", json.string("From a browser"))])
  let shown = fn() { send(api_session_support.ask(browser, http.Get, url)) }
  assert send(add) == refused
  assert send(api_session_support.with_key(add, "wrong")) == refused
  let assert #(200, empty) = shown()
  assert !string.contains(empty, "From a browser")
  let assert #(200, added) = send(with_key(add))
  let id = board.text(added, ["task", "id"])
  let cancel =
    ask(url <> "/" <> id <> "/actions", [#("action", json.string("cancel"))])
  assert send(cancel) == refused
  assert board.status(world, id) == "ready"
  let assert #(200, _) = send(with_key(cancel))
  assert board.status(world, id) == "cancelled"
}
