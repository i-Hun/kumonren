//// The board of a team: who a task is for, that a person accepts the result of
//// an agent, one revision at a time, and who sees the board.

import audit
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option
import gleam/string
import hub/action_log_support as log
import hub/company_people
import hub/context.{Context}
import hub/send_support
import hub/support
import hub/team_board
import hub/team_board_support.{
  type World, World, act, act_as, added, answer, assign, at, board_path,
  complete, create, engine_takes, get, leave, post, read, revision, status, text,
  turns, with_world,
}
import people
import sessions

pub fn a_task_is_for_a_member_or_the_agent_test() {
  use world <- with_world
  let body = [
    #("title", json.string("Plan")),
    #("assignee", json.string("agent")),
  ]
  let url = board_path(world.team)
  let assert #(200, first) = post(world, url, "create-1", body)
  let id = text(first, ["task", "id"])
  assert text(first, ["task", "assignee"]) == "agent"
  let assert #(200, again) = post(world, url, "create-1", body)
  assert text(again, ["task", "id"]) == id
  assert string.contains(again, "\"replayed\":true")
  let assert #(200, moved) = assign(world, id, world.bo.id, 0)
  assert text(moved, ["task", "assignee"]) == world.bo.id
  // The repeat of the create still finds its task.
  let assert #(200, repeated) = post(world, url, "create-1", body)
  assert text(repeated, ["task", "id"]) == id
  assert post(world, url, "create-1", [#("title", json.string("Other"))])
    == #(409, "{\"error\":\"idempotency_key_reused\"}")
  let stranger = company_people.someone(world.db, "Stranger").id
  let refused = #(422, "{\"error\":\"invalid_assignee\"}")
  assert create(world, "No", stranger) == refused
  assert assign(world, id, stranger, 1) == refused
  let assert #(200, listed) = get(world, url)
  assert string.contains(listed, id)
}

pub fn a_late_assignment_never_undoes_a_newer_one_test() {
  use world <- with_world
  let id = added(world, "Whose", "agent")
  let assert #(200, first) = assign(world, id, world.bo.id, 0)
  assert string.contains(first, "\"assignment\":1")
  let assert #(200, second) = assign(world, id, "agent", 1)
  assert string.contains(second, "\"assignment\":2")
  // The first call comes again.
  assert assign(world, id, world.bo.id, 0)
    == #(409, "{\"error\":\"not_allowed\"}")
  assert text(read(world, id), ["task", "assignee"]) == "agent"
  assert act(world, id, "assign", [#("assignee", json.string(world.bo.id))])
    == #(422, "{\"error\":\"invalid_assignment\"}")
}

pub fn a_blank_title_is_refused_test() {
  use world <- with_world
  let refused = #(422, "{\"error\":\"invalid_title\"}")
  assert create(world, " \n\t ", "agent") == refused
  assert create(world, "", "agent") == refused
}

pub fn a_task_given_to_the_agent_needs_acceptance_test() {
  use world <- with_world
  let title = support.fresh("Handed over")
  let id = added(world, title, world.bo.id)
  let assert #(200, _) = assign(world, id, "agent", 0)
  let assert #(200, _) = act(world, id, "start", at(0))
  let #(turn, _) = engine_takes(world, title)
  complete(world, turn, "The answer")
  assert status(world, id) == "review"
}

pub fn a_done_task_is_not_cancelled_test() {
  use world <- with_world
  let parent = added(world, "Done", world.bo.id)
  let child = added(world, "Next", "agent")
  let waits = [#("waits_for", json.array([parent], json.string))]
  let assert #(200, _) = act(world, child, "link", waits)
  let assert #(200, _) = act_as(world, world.bo, parent, "start", at(0))
  let assert #(200, _) = act_as(world, world.bo, parent, "finish", at(1))
  assert act(world, parent, "cancel", [])
    == #(409, "{\"error\":\"not_allowed\"}")
  assert waits_for(world, child) == [parent]
}

pub fn a_link_to_an_unknown_task_links_nothing_test() {
  use world <- with_world
  let known = added(world, "Known", "agent")
  let child = added(world, "Child", "agent")
  let both = [#("waits_for", json.array([known, "none"], json.string))]
  assert act(world, child, "link", both)
    == #(404, "{\"error\":\"unknown_task\"}")
  assert waits_for(world, child) == []
  let bad = [#("waits_for", json.array([known, "a b"], json.string))]
  assert act(world, child, "link", bad)
    == #(422, "{\"error\":\"invalid_parent_id\"}")
}

fn waits_for(world: World, task: String) -> List(String) {
  let assert Ok(ids) =
    json.parse(
      read(world, task),
      decode.at(["task", "waits_for"], decode.list(decode.string)),
    )
  ids
}

pub fn only_a_person_closes_the_task_of_the_agent_test() {
  use world <- with_world
  let title = support.fresh("Report")
  let id = added(world, title, "agent")
  let assert #(200, started) = act(world, id, "start", at(0))
  assert text(started, ["task", "status"]) == "running"
  let #(turn, question) = engine_takes(world, title)
  assert string.contains(question, "Body of " <> title)
  // The agent has no board: its turn can close nothing.
  assert support.call(world.context, turn, turn.token, "tasks", "k1", [
      #("action", json.string("done")),
      #("task", json.string(id)),
    ])
    == #(403, "{\"error\":\"tool_denied\"}")
  assert act(world, id, "finish", at(1))
    == #(403, "{\"error\":\"not_assignee\"}")
  assert act(world, id, "accept", at(1))
    == #(409, "{\"error\":\"not_allowed\"}")
  complete(world, turn, "The answer")
  let shown = read(world, id)
  assert text(shown, ["task", "status"]) == "review"
  assert text(shown, ["run", "state"]) == "done"
  assert text(shown, ["run", "turn_id"]) == turn.id
  assert text(shown, ["run", "started_by"]) == people.local_user.id
  assert string.contains(shown, "\"result\":\"The answer\"")
  assert !string.contains(shown, "private")
  let before = log.mark(world.db)
  let assert #(200, accepted) = act_as(world, world.bo, id, "accept", at(1))
  assert text(accepted, ["task", "status"]) == "done"
  assert log.who(log.targeting(log.after(world.db, before), "task/" <> id))
    != []
  assert list.any(log.who(log.after(world.db, before)), fn(entry) {
    entry.1 == audit.Person(world.bo.id)
  })
}

pub fn acceptance_is_about_one_revision_test() {
  use world <- with_world
  let title = support.fresh("Summary")
  let id = added(world, title, "agent")
  let assert #(200, started) = act(world, id, "start", at(0))
  let assert #(200, repeat) = act(world, id, "start", at(0))
  assert string.contains(started, "\"replayed\":false")
  assert string.contains(repeat, "\"replayed\":true")
  assert act_as(world, world.bo, id, "start", at(0))
    == #(409, "{\"error\":\"stale_claim\"}")
  let name = text(read(world, id), ["run", "conversation"])
  let assert [_] = turns(world, people.local_user.id, name)
  let #(turn, _) = engine_takes(world, title)
  complete(world, turn, "First result")
  let assert #(200, _) =
    act(world, id, "send_back", [
      #("note", json.string("Add the totals")),
      ..at(1)
    ])
  assert status(world, id) == "ready"
  assert act(world, id, "accept", at(1))
    == #(409, "{\"error\":\"not_allowed\"}")
  let assert #(200, _) = act(world, id, "start", at(1))
  let #(second, question) = engine_takes(world, title)
  assert string.contains(question, "Add the totals")
  assert string.contains(question, "First result")
  assert act(world, id, "accept", at(1))
    == #(409, "{\"error\":\"stale_claim\"}")
  complete(world, second, "Second result")
  assert revision(world, id) == 2
  let assert #(200, accepted) = act(world, id, "accept", at(2))
  assert string.contains(accepted, "\"replayed\":false")
  let assert #(200, again) = act(world, id, "accept", at(2))
  assert string.contains(again, "\"replayed\":true")
}

pub fn approving_a_tool_call_accepts_nothing_test() {
  use world <- with_world
  let context =
    Context(
      ..world.context,
      send: option.Some(fn(_) { Ok("delivered") }),
      approval_seconds: 600,
    )
  let world = World(..world, context:)
  let title = support.fresh("Send")
  let id = added(world, title, "agent")
  let assert #(200, _) = act(world, id, "start", at(0))
  let #(turn, _) = engine_takes(world, title)
  let assert #(200, "{\"state\":\"waiting\"}") =
    send_support.send(context, turn, "c1", send_support.arguments)
  let assert #(200, _) = send_support.wait(context, turn)
  assert status(world, id) == "running"
  assert act(world, id, "accept", at(1))
    == #(409, "{\"error\":\"not_allowed\"}")
  let name = text(read(world, id), ["run", "conversation"])
  let session = "/api/v1/teams/" <> world.team <> "/sessions/" <> name
  let assert #(200, conversation) = get(world, session)
  let #(card, digest) = card(conversation)
  let assert #(200, _) =
    post(
      world,
      session <> "/turns/" <> turn.id <> "/approvals/" <> card,
      "approve",
      [
        #("decision", json.string("approve")),
        #("action_digest", json.string(digest)),
      ],
    )
  assert status(world, id) == "running"
  assert act(world, id, "accept", at(1))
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

pub fn only_the_assignee_does_the_task_of_a_person_test() {
  use world <- with_world
  let id = added(world, "Call the bank", world.bo.id)
  let refused = #(403, "{\"error\":\"not_assignee\"}")
  assert act(world, id, "start", at(0)) == refused
  let assert #(200, _) = act_as(world, world.bo, id, "start", at(0))
  assert act(world, id, "finish", at(1)) == refused
  let result = [#("result", json.string("Called")), ..at(1)]
  let assert #(200, done) = act_as(world, world.bo, id, "finish", result)
  assert text(done, ["task", "status"]) == "done"
  let assert #(200, again) = act_as(world, world.bo, id, "finish", result)
  assert string.contains(again, "\"replayed\":true")
  assert string.contains(read(world, id), "\"result\":\"Called\"")
}

pub fn the_board_is_for_members_only_test() {
  use world <- with_world
  let id = added(world, "Secret plan", "agent")
  let unknown = #(404, "{\"error\":\"unknown_session\"}")
  let other =
    company_people.team_of(
      world.db,
      world.admin,
      company_people.someone(world.db, "Cy").id,
    )
  assert get(world, board_path(other)) == unknown
  assert get(world, board_path("no-such-team")) == unknown
  assert get(world, board_path(other) <> "/" <> id) == unknown
  assert create(World(..world, team: other), "x", "agent") == unknown
  assert act(World(..world, team: other), id, "cancel", []) == unknown
  let admin =
    people.Person(id: world.admin, issuer: "i", subject: "s", name: "A")
  assert answer(team_board.list(world.context, admin, world.team)) == unknown
  leave(world, world.bo.id)
  let before = log.mark(world.db)
  assert answer(team_board.list(world.context, world.bo, world.team)) == unknown
  assert answer(team_board.read(world.context, world.bo, world.team, id))
    == unknown
  assert act_as(world, world.bo, id, "cancel", []) == unknown
  assert list.any(log.who(log.after(world.db, before)), fn(entry) {
    entry.3 == audit.Denied
  })
  assert status(world, id) == "ready"
}

pub fn a_run_is_settled_after_its_starter_left_test() {
  use world <- with_world
  let title = support.fresh("Orphan")
  let id = added(world, title, "agent")
  let assert #(200, _) = act_as(world, world.bo, id, "start", at(0))
  let #(turn, _) = engine_takes(world, title)
  leave(world, world.bo.id)
  complete(world, turn, "Done anyway")
  assert status(world, id) == "review"
  let assert [sessions.Turn(state: sessions.Done(..), ..)] =
    turns(world, world.bo.id, text(read(world, id), ["run", "conversation"]))
  Nil
}
