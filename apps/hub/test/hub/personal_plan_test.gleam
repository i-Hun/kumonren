//// A project that the agent plans from one chat turn, on PostgreSQL.

import audit
import autonomy_store
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/http
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/api_session_support as browser
import hub/company_people
import hub/context.{type Context}
import hub/delegation_support as turns
import hub/openapi.{Array, Flag, Text} as doc
import hub/send_support
import hub/support
import hub/team_board/due
import hub/team_board/settle
import hub/team_board/shared
import person_autonomy
import storage
import task_personal
import tasks

type Owner {
  Owner(context: Context, browser: browser.Browser, id: String)
}

fn with_owner(run: fn(Owner) -> Nil) -> Nil {
  use db <- support.with_database
  let hub = support.with_sandboxes(support.hub(db, None))
  let #(signed_in, user, id) = browser.company(hub, "Owner")
  let assert Some(provider) = signed_in.company
  let context = company_people.hub_of(signed_in, provider)
  support.drain(context)
  let assert Ok(Nil) =
    autonomy_store.choose_mode(db, id, person_autonomy.Limited)
  run(Owner(context, user, id))
  support.drain(context)
}

fn chat(owner: Owner) -> support.Turn {
  let name = support.fresh("chat")
  let request =
    browser.message(owner.browser, name, name)
    |> browser.with_key(owner.browser.form_key)
  let assert #(202, _) = support.send(owner.context, request)
  turns.take(owner.context, name).0
}

fn tool(
  owner: Owner,
  turn: support.Turn,
  key: String,
  fields: List(#(String, json.Json)),
) -> #(Int, String) {
  support.call(owner.context, turn, turn.token, "tasks", key, fields)
}

fn card(owner: Owner, id: String) -> tasks.Task {
  let assert Ok(found) =
    tasks.get(owner.context.tasks, "person/" <> owner.id, id)
  found
}

fn board(owner: Owner) -> doc.Value {
  let request = browser.ask(owner.browser, http.Get, "/api/v1/board")
  let assert #(200, body) = support.send(owner.context, request)
  doc.parse(body)
}

fn post(
  owner: Owner,
  path: String,
  fields: List(#(String, json.Json)),
) -> #(Int, String) {
  let request =
    support.post("/api/v1/board" <> path, "", support.fresh("key"), fields)
    |> browser.with_cookie(owner.browser.cookie)
    |> browser.with_key(owner.browser.form_key)
  support.send(owner.context, request)
}

fn item(
  ref: String,
  title: String,
  assignee: String,
  waits_for: List(String),
) -> json.Json {
  json.object([
    #("ref", json.string(ref)),
    #("title", json.string(title)),
    #("body", json.string("Goal of " <> title)),
    #("assignee", json.string(assignee)),
    #("waits_for", json.array(waits_for, json.string)),
  ])
}

fn plan(project: String, cards: List(json.Json)) -> List(#(String, json.Json)) {
  [
    #("action", json.string("plan")),
    #("title", json.string(project)),
    #("body", json.string("Deliver " <> project)),
    #("cards", json.preprocessed_array(cards)),
  ]
}

/// The ids of the project and of its cards, in the order of the plan.
fn ids(body: String) -> #(String, List(String)) {
  let value = doc.parse(body)
  let assert Text(project) = doc.at(value, ["planned", "project"])
  let assert Array(cards) = doc.at(value, ["planned", "cards"])
  let found =
    list.map(cards, fn(entry) {
      let assert Text(id) = doc.at(entry, ["id"])
      id
    })
  #(project, found)
}

fn size(owner: Owner) -> Int {
  let assert Array(cards) = doc.at(board(owner), ["tasks"])
  list.length(cards)
}

pub fn a_plan_is_stored_whole_held_and_made_once_test() -> Nil {
  use owner <- with_owner
  let turn = chat(owner)
  let marker = support.fresh("whole")
  let first = item("a", marker <> " one", "agent", [])
  // The second card names a later one, so nothing of the plan stays.
  let broken =
    plan(marker, [item("b", "early", "agent", ["c"]), item("c", "x", "me", [])])
  let assert #(422, _) = tool(owner, turn, "broken", broken)
  assert size(owner) == 0
  let many =
    list.repeat(Nil, 120)
    |> list.index_map(fn(_, index) {
      let ref = "c" <> string.inspect(index)
      item(ref, ref, "agent", case index {
        0 -> []
        _ -> ["c" <> string.inspect(index - 1)]
      })
    })
  let request = plan(marker, many)
  let assert #(200, stored) = tool(owner, turn, "plan", request)
  let #(project, cards) = ids(stored)
  assert doc.at(doc.parse(stored), ["planned", "held"]) == Flag(True)
  assert list.length(cards) == 120
  let assert #(200, again) = tool(owner, turn, "plan", request)
  assert ids(again) == #(project, cards)
  assert size(owner) == 121
  assert list.length(card(owner, project).parents) == 120
  let assert #(409, _) = tool(owner, turn, "plan", plan(marker, [first]))
  due.pass(owner.context)
  let assert [head, ..] = cards
  assert card(owner, head).status == tasks.Ready
  assert card(owner, head).claim_no == 0
  let assert Array([held]) = doc.at(board(owner), ["plans"])
  assert doc.at(held, ["project"]) == Text(project)
  let action = [#("action", json.string("start"))]
  let assert #(200, _) = post(owner, "/plans/" <> project, action)
  due.pass(owner.context)
  assert card(owner, head).status == tasks.Running
  assert doc.at(board(owner), ["plans"]) == Array([])
  turns.finish(owner.context, turn, "Planned")
}

pub fn a_failed_card_holds_what_waits_for_it_and_the_plan_can_change_test() -> Nil {
  use owner <- with_owner
  let context = owner.context
  let assert #(200, _) = post(owner, "/plans", [#("ask", json.bool(False))])
  let turn = chat(owner)
  let marker = support.fresh("fails")
  let cards = [
    item("a", marker <> " alpha", "agent", []),
    item("b", marker <> " beta", "agent", []),
    item("c", marker <> " gamma", "agent", ["a", "b"]),
  ]
  let assert #(200, stored) = tool(owner, turn, "plan", plan(marker, cards))
  let assert #(project, [a, b, c]) = ids(stored)
  assert doc.at(doc.parse(stored), ["planned", "held"]) == Flag(False)
  turns.finish(context, turn, "Started")
  due.pass(context)
  // Cards with nothing to wait for run beside each other.
  assert card(owner, a).status == tasks.Running
  assert card(owner, b).status == tasks.Running
  let #(alpha, _) = turns.take(context, marker <> " alpha")
  let #(beta, _) = turns.take(context, marker <> " beta")
  turns.finish(context, alpha, "Alpha done")
  turns.finish(context, beta, "Blocked: no access")
  settle.pass(context)
  due.pass(context)
  assert card(owner, a).status == tasks.Done
  assert card(owner, b).status == tasks.Blocked
  assert card(owner, c).status == tasks.Todo
  assert card(owner, project).status == tasks.Todo

  let next = chat(owner)
  let assert #(200, added) =
    tool(owner, next, "add", [
      #("action", json.string("add")),
      #("title", json.string(marker <> " delta")),
      #("body", json.string("Do what beta could not")),
      #("assignee", json.string("agent")),
      #("project", json.string(project)),
    ])
  let assert Text(d) = doc.at(doc.parse(added), ["task", "id"])
  let link = fn(key, action, task, on) {
    tool(owner, next, key, [
      #("action", json.string(action)),
      #("task", json.string(task)),
      #("waits_for", json.array([on], json.string)),
    ])
  }
  let assert #(200, _) = link("link", "link", c, d)
  let assert #(200, _) =
    tool(owner, next, "edit", [
      #("action", json.string("edit")),
      #("task", json.string(c)),
      #("title", json.string(marker <> " gamma revised")),
      #("body", json.string("Use alpha and delta")),
    ])
  let assert #(200, _) = drop_for(owner, next, "drop", b, d)
  // A card that has run is not changed any more.
  let assert #(409, _) = link("late", "link", a, d)
  assert card(owner, b).status == tasks.Cancelled
  assert list.sort(card(owner, c).parents, string.compare)
    == list.sort([a, d], string.compare)
  turns.finish(context, next, "Replaced")
  due.pass(context)
  let #(delta, _) = turns.take(context, marker <> " delta")
  turns.finish(context, delta, "Delta done")
  settle.pass(context)
  due.pass(context)
  let #(gamma, claim) = turns.take(context, marker <> " gamma revised")
  assert string.contains(support.text_of(claim, "question"), "Delta done")
  turns.finish(context, gamma, "Gamma done")
  settle.pass(context)
  due.pass(context)
  let #(whole, claim) = turns.take(context, "This card ends the project")
  assert string.contains(support.text_of(claim, "question"), "Gamma done")
  turns.finish(context, whole, "All of it")
  settle.pass(context)
  // Parts needed no acceptance; the result of the project is the person's.
  assert card(owner, project).status == tasks.Review
}

pub fn a_discarded_plan_starts_nothing_test() -> Nil {
  use owner <- with_owner
  let turn = chat(owner)
  let marker = support.fresh("discard")
  let cards = [
    item("a", marker <> " a", "agent", []),
    item("b", marker <> " b", "me", ["a"]),
  ]
  let assert #(200, stored) = tool(owner, turn, "plan", plan(marker, cards))
  let #(project, found) = ids(stored)
  let action = [#("action", json.string("discard"))]
  let assert #(200, _) = post(owner, "/plans/" <> project, action)
  due.pass(owner.context)
  use id <- list.each([project, ..found])
  assert card(owner, id).status == tasks.Cancelled
  assert card(owner, id).claim_no == 0
}

/// Settles one card without delivering the notices, so that they can be read.
fn settle_card(owner: Owner, id: String) -> Nil {
  let board = shared.personal(owner.context, owner.id, audit.Engine)
  let _turn = settle.on_board(board, card(owner, id))
  Nil
}

/// The notices that wait for the conversations, as card, event and session.
fn notices(owner: Owner) -> List(#(String, String, String)) {
  let assert Ok(rows) = task_personal.pending(owner.context.database)
  list.filter(rows, fn(row) { row.board_id == "person/" <> owner.id })
  |> list.map(fn(row) { #(row.task_id, row.event, row.session_id) })
}

fn add_part(
  owner: Owner,
  turn: support.Turn,
  key: String,
  project: String,
  title: String,
) -> String {
  let assert #(200, added) =
    tool(owner, turn, key, [
      #("action", json.string("add")),
      #("title", json.string(title)),
      #("body", json.string("Goal of " <> title)),
      #("assignee", json.string("agent")),
      #("project", json.string(project)),
    ])
  let assert Text(id) = doc.at(doc.parse(added), ["task", "id"])
  id
}

pub fn only_failures_and_the_project_report_to_its_conversation_test() -> Nil {
  use owner <- with_owner
  let context = owner.context
  let assert #(200, _) = post(owner, "/plans", [#("ask", json.bool(False))])
  let turn = chat(owner)
  let marker = support.fresh("notice")
  let cards = [item("a", marker <> " first", "agent", [])]
  let assert #(200, stored) = tool(owner, turn, "plan", plan(marker, cards))
  let assert #(project, [first]) = ids(stored)
  turns.finish(context, turn, "Started")
  // A part added from another chat belongs to the conversation of the project.
  let other = chat(owner)
  let second = add_part(owner, other, "add", project, marker <> " second")
  turns.finish(context, other, "Added")
  due.pass(context)
  let #(one, _) = turns.take(context, marker <> " first")
  let #(two, _) = turns.take(context, marker <> " second")
  turns.finish(context, one, "First done")
  turns.finish(context, two, "Blocked: no access")
  settle_card(owner, first)
  settle_card(owner, second)
  let assert [#(failed, "blocked", session)] = notices(owner)
  assert failed == second
  let next = chat(owner)
  let third = add_part(owner, next, "third", project, marker <> " third")
  let assert #(200, _) = drop_for(owner, next, "drop", second, third)
  turns.finish(context, next, "Dropped")
  due.pass(context)
  let #(three, _) = turns.take(context, marker <> " third")
  turns.finish(context, three, "Third done")
  settle_card(owner, third)
  due.pass(context)
  let #(whole, _) = turns.take(context, "This card ends the project")
  turns.finish(context, whole, "All of it")
  settle_card(owner, project)
  assert notices(owner)
    == [#(second, "blocked", session), #(project, "review", session)]
}

pub fn a_cancelled_project_takes_what_has_not_started_test() -> Nil {
  use owner <- with_owner
  let turn = chat(owner)
  let marker = support.fresh("cancel")
  let cards = [
    item("a", marker <> " a", "agent", []),
    item("b", marker <> " b", "me", ["a"]),
  ]
  let assert #(200, stored) = tool(owner, turn, "plan", plan(marker, cards))
  let #(project, found) = ids(stored)
  let drop = [
    #("action", json.string("drop")),
    #("task", json.string(project)),
  ]
  let assert #(200, _) = tool(owner, turn, "drop", drop)
  // A retry of the drop changes nothing.
  let assert #(200, _) = tool(owner, turn, "drop-again", drop)
  assert doc.at(board(owner), ["plans"]) == Array([])
  use id <- list.each([project, ..found])
  assert card(owner, id).status == tasks.Cancelled
}

pub fn a_plan_with_a_finished_card_can_still_be_discarded_test() -> Nil {
  use owner <- with_owner
  let turn = chat(owner)
  let marker = support.fresh("finished")
  let cards = [
    item("a", marker <> " mine", "me", []),
    item("b", marker <> " theirs", "agent", ["a"]),
  ]
  let assert #(200, stored) = tool(owner, turn, "plan", plan(marker, cards))
  let assert #(project, [mine, theirs]) = ids(stored)
  let store = owner.context.tasks
  let board_id = "person/" <> owner.id
  let assert Ok(lease) =
    tasks.claim(
      store,
      board_id,
      mine,
      owner.id,
      support.fresh("c"),
      60,
      Some(owner.id),
    )
  let assert Ok(_) =
    tasks.finish(store, board_id, mine, lease.claim_no, result: None)
  let action = [#("action", json.string("discard"))]
  let assert #(200, _) = post(owner, "/plans/" <> project, action)
  assert card(owner, mine).status == tasks.Done
  assert card(owner, theirs).status == tasks.Cancelled
  assert card(owner, project).status == tasks.Cancelled
}

pub fn only_an_unstarted_card_is_rewritten_and_never_emptied_test() -> Nil {
  use owner <- with_owner
  let context = owner.context
  let assert #(200, _) = post(owner, "/plans", [#("ask", json.bool(False))])
  let turn = chat(owner)
  let marker = support.fresh("edit")
  let cards = [
    item("a", marker <> " a", "agent", []),
    item("b", marker <> " b", "agent", ["a"]),
  ]
  let assert #(200, stored) = tool(owner, turn, "plan", plan(marker, cards))
  let assert #(_, [a, b]) = ids(stored)
  let edit = fn(key, id, fields) {
    tool(owner, turn, key, [
      #("action", json.string("edit")),
      #("task", json.string(id)),
      #("title", json.string("Renamed")),
      ..fields
    ])
  }
  let body = [#("body", json.string("New goal"))]
  let assert #(422, _) = edit("no-body", b, [])
  due.pass(context)
  assert card(owner, a).status == tasks.Running
  let assert #(409, _) = edit("running", a, body)
  let assert #(200, _) = edit("waiting", b, body)
  assert card(owner, b).body == "New goal"
}

fn drop_for(
  owner: Owner,
  turn: support.Turn,
  key: String,
  task: String,
  replacement: String,
) -> #(Int, String) {
  tool(owner, turn, key, [
    #("action", json.string("drop")),
    #("task", json.string(task)),
    #("replacement", json.string(replacement)),
  ])
}

fn unlink(
  owner: Owner,
  turn: support.Turn,
  key: String,
  task: String,
  parent: String,
) -> #(Int, String) {
  tool(owner, turn, key, [
    #("action", json.string("unlink")),
    #("task", json.string(task)),
    #("waits_for", json.array([parent], json.string)),
  ])
}

fn act_on(
  owner: Owner,
  id: String,
  fields: List(#(String, json.Json)),
) -> #(Int, String) {
  post(owner, "/" <> id <> "/actions", fields)
}

pub fn a_part_stays_a_part_until_it_is_cancelled_test() -> Nil {
  use owner <- with_owner
  let turn = chat(owner)
  let marker = support.fresh("edges")
  let cards = [
    item("a", marker <> " a", "me", []),
    item("b", marker <> " b", "me", []),
  ]
  let assert #(200, stored) = tool(owner, turn, "plan", plan(marker, cards))
  let assert #(project, [a, b]) = ids(stored)
  let assert #(409, _) = unlink(owner, turn, "agent", project, a)
  let public = [
    #("action", json.string("unlink")),
    #("waits_for", json.array([a], json.string)),
  ]
  let assert #(409, _) = act_on(owner, project, public)
  assert list.length(card(owner, project).parents) == 2
  // A cancelled part keeps its place: what waits for it does not start.
  let assert #(200, _) = act_on(owner, b, [#("action", json.string("cancel"))])
  assert list.length(card(owner, project).parents) == 2
  assert card(owner, project).status == tasks.Todo
  let assert #(409, _) = unlink(owner, turn, "cancelled", project, b)
  Nil
}

pub fn a_failed_part_is_dropped_only_for_a_replacement_test() -> Nil {
  use owner <- with_owner
  let context = owner.context
  let assert #(200, _) = post(owner, "/plans", [#("ask", json.bool(False))])
  let turn = chat(owner)
  let marker = support.fresh("middle")
  let cards = [
    item("a", marker <> " first", "agent", []),
    item("b", marker <> " middle", "agent", ["a"]),
    item("c", marker <> " last", "agent", ["b"]),
  ]
  let assert #(200, stored) = tool(owner, turn, "plan", plan(marker, cards))
  let assert #(project, [a, b, c]) = ids(stored)
  turns.finish(context, turn, "Started")
  due.pass(context)
  let #(first, _) = turns.take(context, marker <> " first")
  turns.finish(context, first, "First done")
  settle.pass(context)
  due.pass(context)
  let #(middle, _) = turns.take(context, marker <> " middle")
  turns.finish(context, middle, "Blocked: no access")
  settle.pass(context)
  let next = chat(owner)
  let drop = [#("action", json.string("drop")), #("task", json.string(b))]
  let assert #(422, _) = tool(owner, next, "alone", drop)
  // Neither taking the link away nor naming finished work replaces it.
  let assert #(409, _) = unlink(owner, next, "unlink", c, b)
  let assert #(409, _) = drop_for(owner, next, "done", b, a)
  let d = add_part(owner, next, "add", project, marker <> " other way")
  let assert #(409, _) = drop_for(owner, next, "unlinked", b, d)
  due.pass(context)
  assert card(owner, b).status == tasks.Blocked
  assert card(owner, c).status == tasks.Todo
  assert card(owner, c).parents == [b]
  let link = [
    #("action", json.string("link")),
    #("task", json.string(c)),
    #("waits_for", json.array([d], json.string)),
  ]
  let assert #(200, _) = tool(owner, next, "link", link)
  let assert #(200, _) = drop_for(owner, next, "replaced", b, d)
  assert card(owner, b).status == tasks.Cancelled
  assert card(owner, c).parents == [d]
  assert card(owner, c).status == tasks.Todo
  due.pass(context)
  let #(other, _) = turns.take(context, marker <> " other way")
  turns.finish(context, other, "Done another way")
  settle.pass(context)
  assert card(owner, d).status == tasks.Done
  // The answer to a repeat does not change when the replacement has finished.
  let assert #(200, _) = drop_for(owner, next, "replaced", b, d)
  assert card(owner, c).parents == [d]
}

pub fn a_card_that_has_run_is_not_changed_when_it_comes_back_test() -> Nil {
  use owner <- with_owner
  let context = owner.context
  let turn = chat(owner)
  let marker = support.fresh("returned")
  let cards = [item("a", marker <> " part", "agent", [])]
  let assert #(200, stored) = tool(owner, turn, "plan", plan(marker, cards))
  let assert #(project, [a]) = ids(stored)
  turns.finish(context, turn, "Started")
  due.pass(context)
  let #(part, _) = turns.take(context, marker <> " part")
  turns.finish(context, part, "Part done")
  settle.pass(context)
  due.pass(context)
  let #(whole, _) = turns.take(context, "This card ends the project")
  turns.finish(context, whole, "All of it")
  settle.pass(context)
  let assert #(200, _) =
    act_on(owner, project, [
      #("action", json.string("send_back")),
      #("revision", json.int(1)),
      #("note", json.string("Once more")),
    ])
  assert card(owner, project).status == tasks.Ready
  let next = chat(owner)
  let assert #(409, _) =
    tool(owner, next, "edit", [
      #("action", json.string("edit")),
      #("task", json.string(project)),
      #("title", json.string("Renamed")),
      #("body", json.string("New goal")),
    ])
  let assert #(409, _) = unlink(owner, next, "unlink", project, a)
  let before = size(owner)
  let assert #(409, _) =
    tool(owner, next, "grow", [
      #("action", json.string("add")),
      #("title", json.string(marker <> " more")),
      #("body", json.string("One more part")),
      #("assignee", json.string("agent")),
      #("project", json.string(project)),
    ])
  assert size(owner) == before
  assert card(owner, project).parents == [a]
  let assert #(409, _) =
    tool(owner, next, "drop", [
      #("action", json.string("drop")),
      #("task", json.string(project)),
    ])
  assert card(owner, project).title == marker
}

fn read(
  owner: Owner,
  turn: support.Turn,
  key: String,
  fields: List(#(String, json.Json)),
) -> String {
  let arguments = json.to_string(json.object(fields))
  let answer =
    support.call(owner.context, turn, turn.token, "send", key, [
      #("call_id", json.string(key)),
      #("tool", json.string("read_prerequisite")),
      #("arguments", json.string(arguments)),
    ])
  send_support.content(answer)
}

pub fn a_large_project_reads_every_result_of_its_parts_test() -> Nil {
  use owner <- with_owner
  let context = owner.context
  let assert #(200, _) = post(owner, "/plans", [#("ask", json.bool(False))])
  let turn = chat(owner)
  let marker = support.fresh("large")
  let cards =
    list.repeat(Nil, 33)
    |> list.index_map(fn(_, index) {
      let ref = "c" <> int.to_string(index)
      item(ref, marker <> " " <> ref, "me", [])
    })
  let assert #(200, stored) = tool(owner, turn, "plan", plan(marker, cards))
  let #(project, parts) = ids(stored)
  turns.finish(context, turn, "Started")
  let board_id = "person/" <> owner.id
  // The last prerequisite in the order of the card has a long result.
  let assert Ok(last) = list.last(card(owner, project).parents)
  let long = string.repeat("x", 20_000) <> "the very end"
  list.each(parts, fn(id) {
    let assert Ok(lease) =
      tasks.claim(
        owner.context.tasks,
        board_id,
        id,
        owner.id,
        support.fresh("c"),
        60,
        Some(owner.id),
      )
    let result = case id == last {
      True -> long
      False -> "Result of " <> id
    }
    let assert Ok(_) =
      tasks.finish(
        owner.context.tasks,
        board_id,
        id,
        lease.claim_no,
        result: Some(result),
      )
  })
  due.pass(context)
  let #(whole, claim) = turns.take(context, "Deliver " <> marker)
  let assert Ok(offered) =
    json.parse(claim, decode.at(["tools"], decode.list(decode.string)))
  assert list.contains(offered, "read_prerequisite")
  let listed = read(owner, whole, "list", [])
  assert string.contains(listed, "Next offset: 20")
  let rest = read(owner, whole, "rest", [#("offset", json.int(20))])
  assert string.contains(rest, last)
  let page = fn(key, offset) {
    read(owner, whole, key, [
      #("task", json.string(last)),
      #("offset", json.int(offset)),
    ])
  }
  assert string.contains(page("one", 0), "Next offset: 8000")
  assert string.contains(page("three", 16_000), "the very end")
  // Nothing but the prerequisites of this claim can be read.
  let other = chat(owner)
  let assert #(200, added) =
    tool(owner, other, "own", [
      #("action", json.string("add")),
      #("title", json.string(marker <> " stranger")),
      #("assignee", json.string("me")),
    ])
  let assert Text(stranger) = doc.at(doc.parse(added), ["task", "id"])
  let refused =
    read(owner, whole, "stranger", [#("task", json.string(stranger))])
  assert string.starts_with(refused, "Not read:")
}

pub fn a_dropped_project_leaves_a_part_that_came_back_test() -> Nil {
  use owner <- with_owner
  let context = owner.context
  let assert #(200, _) = post(owner, "/plans", [#("ask", json.bool(False))])
  let turn = chat(owner)
  let marker = support.fresh("back")
  let cards = [
    item("a", marker <> " tried", "agent", []),
    item("b", marker <> " untouched", "me", []),
  ]
  let assert #(200, stored) = tool(owner, turn, "plan", plan(marker, cards))
  let assert #(project, [a, b]) = ids(stored)
  turns.finish(context, turn, "Started")
  due.pass(context)
  let #(tried, _) = turns.take(context, marker <> " tried")
  turns.finish(context, tried, "Blocked: no access")
  settle.pass(context)
  let assert #(200, _) =
    act_on(owner, a, [
      #("action", json.string("unblock")),
      #("revision", json.int(1)),
    ])
  assert card(owner, a).status == tasks.Ready
  let next = chat(owner)
  let drop = [#("action", json.string("drop")), #("task", json.string(project))]
  let assert #(200, _) = tool(owner, next, "drop", drop)
  assert card(owner, project).status == tasks.Cancelled
  assert card(owner, b).status == tasks.Cancelled
  assert card(owner, a).status == tasks.Ready
}

pub fn a_card_that_fails_while_it_is_dropped_needs_a_replacement_test() -> Nil {
  use owner <- with_owner
  let context = owner.context
  let assert #(200, _) = post(owner, "/plans", [#("ask", json.bool(False))])
  let turn = chat(owner)
  let marker = support.fresh("race")
  let cards = [
    item("a", marker <> " failing", "agent", []),
    item("b", marker <> " waiting", "agent", ["a"]),
  ]
  let assert #(200, stored) = tool(owner, turn, "plan", plan(marker, cards))
  let assert #(_, [a, b]) = ids(stored)
  turns.finish(context, turn, "Started")
  due.pass(context)
  let _ = turns.take(context, marker <> " failing")
  let next = chat(owner)
  let answered = process.new_subject()
  // The hub of a test has one connection: the attempt needs its own.
  let second = support.start_database()
  // It ends as blocked and holds the card while the drop arrives.
  let assert Ok(Nil) =
    storage.transaction(second.data, fn(_) { Nil }, fn(tx) {
      let assert Ok(_) =
        tasks.block(
          tasks.postgres(tx),
          "person/" <> owner.id,
          a,
          1,
          tasks.NeedsInput,
          "No access",
        )
      process.spawn(fn() {
        let drop = [#("action", json.string("drop")), #("task", json.string(a))]
        process.send(answered, tool(owner, next, "drop", drop))
      })
      process.sleep(1000)
      Ok(Nil)
    })
  let assert Ok(#(422, _)) = process.receive(answered, within: 20_000)
  assert card(owner, a).status == tasks.Blocked
  assert card(owner, b).parents == [a]
  process.send_exit(second.pid)
}
