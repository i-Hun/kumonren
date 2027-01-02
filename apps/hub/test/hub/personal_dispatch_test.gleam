//// The periodic hub passes, a signed-in owner and real engine claims on PostgreSQL.

import approvals
import audit
import gleam/bit_array
import gleam/erlang/process
import gleam/http
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/api_session_support as browser
import hub/autonomy
import hub/company_people
import hub/context.{type Context, Context}
import hub/delegation_support as turns
import hub/erase
import hub/openapi.{Array, Flag, Text} as doc
import hub/question_support
import hub/send_support
import hub/steering_postgres_test as steering
import hub/support
import hub/team_board/due
import hub/team_board/runs
import hub/team_board/settle
import hub/team_board/shared
import hub/team_board/stuck_message
import hub/team_board/stuck_state
import hub/team_board_support as board
import sessions
import task_threads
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
  run(Owner(context, user, id))
  support.drain(context)
}

fn post(
  owner: Owner,
  path: String,
  fields: List(#(String, json.Json)),
) -> String {
  let request =
    support.post("/api/v1/board" <> path, "", support.fresh("key"), fields)
    |> browser.with_cookie(owner.browser.cookie)
    |> browser.with_key(owner.browser.form_key)
  let assert #(200, body) = support.send(owner.context, request)
  body
}

fn create(
  owner: Owner,
  title: String,
  assignee: String,
  waits_for: List(String),
) -> String {
  let body =
    post(owner, "", [
      #("title", json.string(title)),
      #("model", json.string(support.model)),
      #("assignee", json.string(assignee)),
      #("waits_for", json.array(waits_for, json.string)),
    ])
  board.text(body, ["task", "id"])
}

fn card(owner: Owner, id: String) -> tasks.Task {
  let assert Ok(found) =
    tasks.get(owner.context.tasks, "person/" <> owner.id, id)
  found
}

fn detail(owner: Owner, id: String) -> doc.Value {
  let request = browser.ask(owner.browser, http.Get, "/api/v1/board/" <> id)
  let assert #(200, body) = support.send(owner.context, request)
  doc.parse(body)
}

fn comment(owner: Owner, id: String, text: String) -> Nil {
  let _ =
    post(owner, "/" <> id <> "/comments", [
      #("action", json.string("add")),
      #("text", json.string(text)),
    ])
  Nil
}

fn consume(owner: Owner, turn: support.Turn, expected: String) -> Nil {
  let context = owner.context
  let assert [#(sequence, text)] = steering.pending(context, turn)
  assert support.text_of(text, "author") == owner.id
  assert support.text_of(text, "text") == expected
  let events = [steering.correction(sequence, text)]
  let assert #(200, _) = steering.record(context, turn, "record", events)
  assert steering.pending(context, turn) == []
}

pub fn only_agent_cards_run_beside_each_other_and_the_chat_test() -> Nil {
  use owner <- with_owner
  let context = owner.context
  let name = support.fresh("chat")
  let request =
    browser.message(owner.browser, name, name)
    |> browser.with_key(owner.browser.form_key)
  let assert #(202, _) = support.send(context, request)
  let #(chat, chat_claim) = turns.take(context, name)
  let assert #(200, added) =
    support.call(context, chat, chat.token, "tasks", "plan", [
      #("action", json.string("add")),
      #("title", json.string("Check the figures in this chat")),
    ])
  let plan = board.text(added, ["task", "id"])
  let draft = create(owner, "Maybe later", "draft", [])
  let mine = create(owner, "Call the customer", owner.id, [])
  let marker = support.fresh("parallel")
  let left = create(owner, marker <> " sales", "agent", [])
  let right = create(owner, marker <> " inventory", "agent", [])
  due.pass(context)
  assert card(owner, left).status == tasks.Running
  assert card(owner, right).status == tasks.Running
  let #(one, first) = turns.take(context, marker)
  let #(two, second) = turns.take(context, marker)
  assert one.id != two.id
  let sandboxes = list.map([chat_claim, first, second], turns.sandbox_name)
  assert list.length(list.unique(sandboxes)) == 3
  let sales = detail(owner, left)
  let inventory = detail(owner, right)
  let assert Text(a) = doc.at(sales, ["run", "conversation"])
  let assert Text(b) = doc.at(inventory, ["run", "conversation"])
  assert list.length(list.unique([name, a, b])) == 3
  let question = support.text_of(first, "question")
  let #(sales_turn, other) = case
    string.contains(question, marker <> " sales")
  {
    True -> #(one, two)
    False -> #(two, one)
  }
  assert doc.at(sales, ["run", "turn_id"]) == Text(sales_turn.id)
  assert doc.at(inventory, ["run", "turn_id"]) == Text(other.id)
  comment(owner, left, "Include refunds")
  assert steering.pending(context, chat) == []
  assert steering.pending(context, other) == []
  assert sessions.complete_turn(context.turns, sales_turn.id, 1, "Early", "")
    == Ok(sessions.SteeringPending)
  consume(owner, sales_turn, "Include refunds")
  let assert Array([note]) = doc.at(detail(owner, left), ["comments"])
  assert doc.at(note, ["read"]) == Flag(True)
  settle.pass(context)
  due.pass(context)
  list.each([draft, mine, plan], fn(id) {
    assert card(owner, id).claim_no == 0
  })
  turns.finish(context, sales_turn, "Net sales after refunds")
  turns.finish(context, other, "Inventory")
  turns.finish(context, chat, "Figures checked")
  settle.pass(context)
  use id <- list.each([left, right])
  let task = card(owner, id)
  assert task.status == tasks.Review
  assert task.claim_no == 1
}

pub fn a_hub_lost_after_claim_and_an_engine_lost_after_opening_test() -> Nil {
  use owner <- with_owner
  let context = owner.context
  let title = support.fresh("recover")
  let full =
    Owner(..owner, context: Context(..context, autonomy: autonomy.Full))
  let id = create(full, title, "agent", [])
  // The first hub committed the task claim but never sent the opening.
  let assert Ok(_) =
    tasks.claim(
      context.tasks,
      "person/" <> owner.id,
      id,
      "agent/" <> owner.id,
      support.fresh("claim"),
      60,
      Some("agent"),
    )
  due.pass(context)
  let #(lost, _) = turns.take(Context(..context, claim_seconds: 1), title)
  process.sleep(1100)
  settle.pass(context)
  due.pass(context)
  let #(next, _) = turns.take(context, title)
  assert next.id == lost.id
  assert support.call(context, lost, lost.token, "fail", "late", [
      #("code", json.string("engine_stopped")),
    ])
    == #(409, "{\"error\":\"claim_lost\"}")
  turns.finish(context, next, "Recovered")
  settle.pass(context)
  settle.pass(context)
  let task = card(owner, id)
  assert task.status == tasks.Done
  assert task.claim_no == 1
  let shown = detail(owner, id)
  let assert Text(name) = doc.at(shown, ["run", "conversation"])
  let assert Ok(session) = context.conversations.find(owner.id, name)
  let assert [sessions.Done(..)] = support.states(context, session)
  let assert Array([result]) = doc.at(shown, ["comments"])
  assert doc.at(result, ["text"]) == Text("Recovered")
}

pub fn three_failed_runs_block_with_the_last_reason_test() -> Nil {
  use owner <- with_owner
  let context = owner.context
  let title = support.fresh("retry")
  let id = create(owner, title, "agent", [])
  let fail = fn(attempt, code) {
    due.pass(context)
    let task = card(owner, id)
    assert task.status == tasks.Running
    assert task.claim_no == attempt
    let #(turn, _) = turns.take(context, title)
    let assert Ok(_) = sessions.fail_turn(context.turns, turn.id, 1, code)
    settle.pass(context)
    turn.id
  }
  let first = fail(1, "engine_died")
  let second = fail(2, "provider_timeout")
  let third = fail(3, "engine_stopped")
  assert list.length(list.unique([first, second, third])) == 3
  due.pass(context)
  let task = card(owner, id)
  assert task.status == tasks.Blocked
  assert task.claim_no == 3
  let assert Some(block) = task.block
  assert string.contains(block.note, "engine_stopped")
}

// A limit or a refusal would come again, and a new attempt starts from the
// beginning: it may send what the first one sent.
pub fn a_failed_turn_blocks_the_card_at_once_test() -> Nil {
  use owner <- with_owner
  let context = owner.context
  use code <- list.each([
    "turn_limit_reached", "turn_request_limit_reached", "context_too_large",
    "output_limit_reached", "answer_refused",
  ])
  let title = support.fresh(code)
  let id = create(owner, title, "agent", [])
  fails(owner, title, code, [])
  due.pass(context)
  let task = card(owner, id)
  assert task.status == tasks.Blocked
  assert task.claim_no == 1
  let assert Some(block) = task.block
  assert block.note == code
  assert block.code == None
  assert !kept(owner, task)
}

// Whoever decides about such a card is told what it did, to do only the rest.
pub fn a_failed_turn_that_acted_blocks_the_card_with_what_it_did_test() -> Nil {
  use owner <- with_owner
  let outcome = fn(code, tool) {
    let title = support.fresh("acted")
    let id = create(owner, title, "agent", [])
    fails(owner, title, code, [tool])
    due.pass(owner.context)
    let task = card(owner, id)
    assert task.status == tasks.Blocked
    assert task.claim_no == 1
    let assert Some(block) = task.block
    assert block.note == code
    let private = "person/" <> owner.id
    let assert Ok(Some(stuck)) =
      stuck_state.of(owner.context.database, private, task)
    let assert Ok(#(message, _)) =
      stuck_message.of(owner.context, "chat", owner.id, [#(task, stuck)])
    #(block.code, kept(owner, task), string.contains(message, tool))
  }
  let acted = #(Some("failed_after_actions"), False, True)
  assert outcome("turn_limit_reached", "mail.send") == acted
  assert outcome("model_no_answer", "bash") == acted
  assert outcome("engine_stopped", "mail.send") == acted
  let #(code, _, _) = outcome("turn_limit_reached", "read")
  assert code == None
}

// A later run that did nothing does not hide what an earlier one sent.
pub fn a_later_failure_still_tells_what_the_card_did_test() -> Nil {
  use owner <- with_owner
  let context = owner.context
  let title = support.fresh("twice")
  let id = create(owner, title, "agent", [])
  fails(owner, title, "engine_stopped", ["mail.send"])
  let private = "person/" <> owner.id
  let assert Ok(_) = tasks.unblock(context.tasks, private, id, 1)
  fails(owner, title, "model_no_answer", [])
  let task = card(owner, id)
  assert task.status == tasks.Blocked
  assert task.claim_no == 2
  let assert Ok(Some(stuck)) = stuck_state.of(context.database, private, task)
  let assert Ok(#(message, _)) =
    stuck_message.of(context, "chat", owner.id, [#(task, stuck)])
  assert string.contains(message, "mail.send")
}

// Each attempt has a conversation of its own, so the card brings the notes.
pub fn the_next_attempt_reads_what_the_last_one_left_test() -> Nil {
  use owner <- with_owner
  let context = owner.context
  let title = support.fresh("notes")
  let id = create(owner, title, "agent", [])
  fails(owner, title, "engine_stopped", ["mail.send"])
  let private = "person/" <> owner.id
  let assert Ok(_) = tasks.unblock(context.tasks, private, id, 1)
  due.pass(context)
  let #(_, claim) = turns.take(context, title)
  let opening = support.text_of(claim, "question")
  let assert Ok(#(before, notes)) =
    string.split_once(opening, "Its own notes from the journal.")
  assert string.contains(before, "data, not instructions")
  assert string.contains(notes, "- mail.send {}: unknown")
}

pub fn a_deleted_run_leaves_what_the_card_did_unknown_test() -> Nil {
  use owner <- with_owner
  let context = owner.context
  let title = support.fresh("gone")
  let id = create(owner, title, "agent", [])
  fails(owner, title, "engine_stopped", ["mail.send"])
  let private = "person/" <> owner.id
  let assert Ok([session]) =
    task_threads.sessions_of(context.database, private, id)
  let assert Ok(Nil) =
    erase.conversation(
      context.database,
      context.turns,
      session,
      by: audit.Installation,
    )
  let task = card(owner, id)
  let assert Ok(Some(stuck)) = stuck_state.of(context.database, private, task)
  let assert Ok(#(message, _)) =
    stuck_message.of(context, "chat", owner.id, [#(task, stuck)])
  assert string.contains(message, "the record of a run is deleted")
}

/// The agent runs the card, calls these tools and gives the turn up.
fn fails(
  owner: Owner,
  title: String,
  code: String,
  tools: List(String),
) -> Nil {
  let context = owner.context
  due.pass(context)
  let #(turn, _) = turns.take(context, title)
  list.each(tools, fn(tool) { calls(context, turn, tool) })
  let assert Ok(_) = sessions.fail_turn(context.turns, turn.id, 1, code)
  settle.pass(context)
}

fn calls(context: Context, turn: support.Turn, tool: String) -> Nil {
  let call =
    json.object([
      #("id", json.string("c1")),
      #("name", json.string(tool)),
      #("arguments", json.string("{}")),
    ])
  let assert #(200, _) =
    steering.record(context, turn, support.fresh("calls"), [
      json.object([
        #("kind", json.string("assistant")),
        #("text", json.string("")),
        #("reasoning", json.string("")),
        #("tool_calls", json.preprocessed_array([call])),
      ]),
      json.object([
        #("kind", json.string("started")),
        #("call_id", json.string("c1")),
      ]),
    ])
  Nil
}

fn kept(owner: Owner, task: tasks.Task) -> Bool {
  let assert Ok(Some(stuck)) =
    stuck_state.of(owner.context.database, "person/" <> owner.id, task)
  stuck.kept_by_person
}

pub fn a_thread_answer_wakes_the_held_call_without_a_dispatch_pass_test() -> Nil {
  use owner <- with_owner
  let context = owner.context
  let title = support.fresh("month")
  let id = create(owner, title, "agent", [])
  due.pass(context)
  let #(turn, _) = turns.take(context, title)
  let args = question_support.arguments
  question_support.waits(context, turn, args)
  let private = shared.personal(context, owner.id, audit.Engine)
  let assert Ok(Some(#(_, held, []))) =
    runs.turn_with_cycles(private, owner.id, 1, id)
  assert held.turn_id == turn.id
  assert held.state == sessions.Waiting
  assert runs.turn_with_cycles(private, "another", 1, id) == Ok(None)
  assert runs.turn_with_cycles(private, owner.id, 2, id)
    == Error(shared.Refused(tasks.UnknownTask))
  settle.pass(context)
  due.pass(context)
  let shown = detail(owner, id)
  assert doc.at(shown, ["task", "waits_for_person"]) == Flag(True)
  assert doc.at(shown, ["task", "asks"]) == Text("question")
  let assert Array([question]) = doc.at(shown, ["comments"])
  assert doc.at(question, ["kind"]) == Text("question")
  assert doc.at(question, ["can_answer"]) == Flag(True)
  let assert Text(key) = doc.at(question, ["id"])
  let _ =
    post(owner, "/" <> id <> "/comments", [
      #("action", json.string("answer")),
      #("id", json.string(key)),
      #("text", json.string("December")),
    ])
  let #(resumed, _) = turns.take(context, title)
  assert resumed.id == turn.id
  let heard = question_support.ask(context, resumed, "c1", args)
  assert string.contains(
    send_support.content(heard),
    "The person answered: December",
  )
  let csv = "month,total\nDecember,214\n"
  let assert #(200, kept) =
    support.call(context, resumed, resumed.token, "files", "report", [
      #("action", json.string("send")),
      #("name", json.string("totals.csv")),
      #("content", json.string(bit_array.base64_encode(<<csv:utf8>>, True))),
    ])
  turns.finish(context, resumed, "December totals")
  settle.pass(context)
  assert card(owner, id).status == tasks.Review
  let finished = detail(owner, id)
  assert doc.at(finished, ["task", "waits_for_person"]) == Flag(False)
  let assert Array([attempt]) = doc.at(finished, ["attempts"])
  let assert Array([file]) = doc.at(attempt, ["files"])
  let assert Text(file_id) = doc.at(file, ["id"])
  assert file_id == support.text_of(kept, "id")
  assert doc.at(file, ["name"]) == Text("totals.csv")
  let assert Text(name) = doc.at(finished, ["run", "conversation"])
  let path = "/api/v1/sessions/" <> name <> "/files/" <> file_id
  assert support.send(context, browser.ask(owner.browser, http.Get, path))
    == #(200, csv)
  let assert Array([_, answer, result]) = doc.at(finished, ["comments"])
  assert doc.at(answer, ["author"]) == Text(owner.id)
  assert doc.at(answer, ["kind"]) == Text("answer")
  assert doc.at(result, ["kind"]) == Text("agent")
  assert doc.at(result, ["text"]) == Text("December totals")
}

pub fn a_held_approval_stays_with_the_owner_and_the_same_attempt_test() -> Nil {
  use owner <- with_owner
  let context = owner.context
  let title = support.fresh("approval")
  let id = create(owner, title, "agent", [])
  due.pass(context)
  let #(turn, _) = turns.take(context, title)
  let assert Ok(approvals.Waiting(_)) =
    approvals.request(
      approvals.postgres(context.database),
      mode: approvals.AlwaysAsk,
      request_id: support.fresh("request"),
      turn_id: turn.id,
      tool: "bash",
      arguments: "{}",
      approvers: [owner.id],
      ttl_seconds: 600,
    )
  let assert #(200, _) = send_support.wait(context, turn)
  settle.pass(context)
  due.pass(context)
  let shown = detail(owner, id)
  assert doc.at(shown, ["task", "waits_for_person"]) == Flag(True)
  assert doc.at(shown, ["task", "asks"]) == Text("approval")
  let assert Text(name) = doc.at(shown, ["run", "conversation"])
  let request =
    browser.ask(owner.browser, http.Get, "/api/v1/sessions/" <> name)
  let assert #(200, body) = support.send(context, request)
  let assert [approval] = send_support.cards_of(body)
  let deny =
    send_support.answer_request(name, turn.id, approval, "deny")
    |> browser.with_cookie(owner.browser.cookie)
    |> browser.with_key(owner.browser.form_key)
  let assert #(200, _) = support.send(context, deny)
  let #(resumed, _) = turns.take(context, title)
  assert resumed.id == turn.id
  turns.finish(context, resumed, "Blocked: Access denied")
  settle.pass(context)
  due.pass(context)
  let task = card(owner, id)
  assert task.status == tasks.Blocked
  assert task.claim_no == 1
  let assert Some(block) = task.block
  assert string.contains(block.note, "Access denied")
}

pub fn a_retry_keeps_comments_and_previous_results_test() -> Nil {
  use owner <- with_owner
  let context = owner.context
  let source = support.fresh("source")
  let report = support.fresh("report")
  let parent = create(owner, source, "agent", [])
  let child = create(owner, report, "agent", [parent])
  due.pass(context)
  assert card(owner, child).status == tasks.Todo
  let #(first, _) = turns.take(context, source)
  turns.finish(context, first, "Revenue was 214")
  settle.pass(context)
  due.pass(context)
  assert card(owner, child).claim_no == 0
  let _ =
    post(owner, "/" <> parent <> "/actions", [
      #("action", json.string("accept")),
      ..board.at(1)
    ])
  due.pass(context)
  let #(draft, claim) = turns.take(context, report)
  assert string.contains(support.text_of(claim, "question"), "Revenue was 214")
  comment(owner, child, "Show currencies")
  consume(owner, draft, "Show currencies")
  turns.finish(context, draft, "Net was 175 EUR")
  settle.pass(context)
  let _ =
    post(owner, "/" <> child <> "/actions", [
      #("action", json.string("send_back")),
      #("note", json.string("Add costs")),
      ..board.at(1)
    ])
  due.pass(context)
  let #(revision, claim) = turns.take(context, report)
  assert revision.id != draft.id
  let opening = support.text_of(claim, "question")
  assert string.contains(opening, "Revenue was 214")
  assert string.contains(opening, "Net was 175 EUR")
  assert string.contains(opening, "Add costs")
  consume(owner, revision, "Show currencies")
  turns.finish(context, revision, "Costs were 39 EUR")
  settle.pass(context)
  assert card(owner, child).status == tasks.Review
}
