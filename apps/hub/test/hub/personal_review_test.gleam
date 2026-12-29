//// An opted-in personal card is reworked and reviewed without a person, on
//// PostgreSQL, through the owner's API and real engine claims.

import change_github
import change_revision.{Check, Evidence, Feedback}
import gleam/bit_array
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/http
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import hub/agent_support
import hub/api_session_support as browser
import hub/autonomy
import hub/company_people
import hub/context.{type Context, Context}
import hub/delegation_support as turns
import hub/support.{type Turn}
import hub/team_board/due
import hub/team_board/settle
import hub/team_board_support as board
import identity
import people
import pog
import task_changes
import tasks
import usage

type Owner {
  Owner(
    context: Context,
    database: pog.Connection,
    browser: browser.Browser,
    id: String,
    reviewer: String,
  )
}

fn with_owner(run: fn(Owner) -> Nil) -> Nil {
  use db <- support.with_database
  let hub = support.with_sandboxes(support.hub(db, None))
  let #(signed_in, user, id) = browser.company(hub, "Owner")
  let assert Some(provider) = signed_in.company
  let context =
    Context(
      ..company_people.hub_of(signed_in, provider),
      autonomy: autonomy.Full,
    )
  let name = support.fresh("reviewer")
  agent_support.publish(db, "company", name, 1, "", "Review the code.")
  support.drain(context)
  run(Owner(context, db, user, id, "company/" <> name))
  support.drain(context)
}

fn policy(
  owner: Owner,
  attempts: Int,
  artifact: List(#(String, json.Json)),
) -> String {
  let config =
    json.object(list.append(
      [
        #("reviewer", json.string(owner.reviewer)),
        #("checks", json.array(["totals"], json.string)),
        #("max_attempts", json.int(attempts)),
        #("deadline", json.int(4_000_000_000)),
        #("budget_micro", json.int(1000)),
      ],
      artifact,
    ))
  "[agent-review]\n" <> json.to_string(config) <> "\nExport the totals."
}

fn script() -> List(#(String, json.Json)) {
  [#("artifact", json.string("report.py"))]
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

fn add(owner: Owner, title: String, body: String) -> #(Int, String) {
  post(owner, "", [
    #("title", json.string(title)),
    #("body", json.string(body)),
    #("model", json.string(support.model)),
    #("assignee", json.string("agent")),
  ])
}

/// Creates the card and lets dispatch open its first attempt.
fn begin(owner: Owner, body: String) -> #(String, String, Turn) {
  let title = support.fresh("Export")
  let assert #(200, created) = add(owner, title, body)
  let id = board.text(created, ["task", "id"])
  due.pass(owner.context)
  let #(worker, _) = turns.take(owner.context, title)
  #(id, title, worker)
}

fn card(owner: Owner, id: String) -> tasks.Task {
  let assert Ok(found) =
    tasks.get(owner.context.tasks, "person/" <> owner.id, id)
  found
}

fn shown(owner: Owner, id: String) -> String {
  let request = browser.ask(owner.browser, http.Get, "/api/v1/board/" <> id)
  let assert #(200, body) = support.send(owner.context, request)
  body
}

fn block_code(owner: Owner, id: String) -> Option(String) {
  let assert Some(block) = card(owner, id).block
  block.code
}

fn stop_reason(owner: Owner, id: String) -> String {
  board.text(shown(owner, id), ["stop_reason"])
}

fn give(owner: Owner, turn: Turn, name: String, content: String) -> Nil {
  let assert #(200, _) =
    support.call(
      owner.context,
      turn,
      turn.token,
      "files",
      support.fresh("give"),
      [
        #("action", json.string("send")),
        #("name", json.string(name)),
        #(
          "content",
          json.string(bit_array.base64_encode(<<content:utf8>>, True)),
        ),
      ],
    )
  Nil
}

const done = "Test result: totals match.\nUsage: python report.py"

fn deliver(owner: Owner, worker: Turn) -> Nil {
  give(owner, worker, "report.py", "print('totals')")
  turns.finish(owner.context, worker, done)
  settle.pass(owner.context)
}

/// Opens the reviewer and returns its turn, revision line and whole prompt.
fn review(owner: Owner, id: String) -> #(Turn, String, String) {
  settle.pass(owner.context)
  let #(turn, claim) = turns.take(owner.context, "Review " <> id)
  let prompt = support.text_of(claim, "question")
  let assert Ok(#(_, rest)) = string.split_once(prompt, "\n")
  let assert Ok(#(header, _)) = string.split_once(rest, "\n")
  #(turn, header, prompt)
}

fn verdict(
  owner: Owner,
  turn: Turn,
  header: String,
  decision: String,
  note: String,
) -> Nil {
  let check = case decision {
    "Approve" -> "PASS totals"
    _ -> "FAIL totals"
  }
  turns.finish(
    owner.context,
    turn,
    header <> "\n" <> decision <> "\n" <> check <> "\nFeedback: " <> note,
  )
  settle.pass(owner.context)
}

fn parallel(owner: Owner) -> Nil {
  use db <- support.with_database
  let other = support.with_sandboxes(support.hub(db, None))
  let other = Context(..owner.context, database: db, turns: other.turns)
  let finished = process.new_subject()
  process.spawn(fn() {
    settle.pass(other)
    due.pass(other)
    process.send(finished, Nil)
  })
  settle.pass(owner.context)
  due.pass(owner.context)
  let assert Ok(Nil) = process.receive(finished, 20_000)
  Nil
}

pub fn an_approved_personal_card_is_delivered_without_a_person_test() -> Nil {
  use owner <- with_owner
  let #(id, _, worker) = begin(owner, policy(owner, 3, script()))
  deliver(owner, worker)
  assert card(owner, id).status == tasks.Review
  // A person's Accept cannot stand in for the reviewer.
  let #(refused, _) =
    post(owner, "/" <> id <> "/actions", [
      #("action", json.string("accept")),
      #("revision", json.int(1)),
    ])
  assert refused != 200
  let #(reviewer, header, prompt) = review(owner, id)
  assert reviewer.id != worker.id
  assert string.contains(prompt, "Artifact: report.py sha256 ")
  assert string.contains(prompt, "print('totals')")
  verdict(owner, reviewer, header, "Approve", "correct")
  assert card(owner, id).status == tasks.Done
  let body = shown(owner, id)
  assert string.contains(body, "report.py")
  assert string.contains(body, "Usage: python report.py")

  // Another person's card and its history do not exist.
  let #(hub, stranger, _) =
    browser.company(support.hub(owner.database, None), "Stranger")
  let request = browser.ask(stranger, http.Get, "/api/v1/board/" <> id)
  let assert #(404, denied) = support.send(hub, request)
  assert !string.contains(denied, "report.py")
}

pub fn a_missing_artifact_returns_to_the_author_test() -> Nil {
  use owner <- with_owner
  let #(id, title, worker) = begin(owner, policy(owner, 3, script()))
  turns.finish(owner.context, worker, done)
  settle.pass(owner.context)
  settle.pass(owner.context)
  let #(second, claim) = turns.take(owner.context, title)
  assert string.contains(claim, "Usage:")
  assert string.contains(claim, "missing artifact: send the file report.py")
  assert card(owner, id).claim_no == 2
  give(owner, second, "report.py", "print('totals')")
  turns.finish(owner.context, second, "Test result: totals match, again.")
  settle.pass(owner.context)
  settle.pass(owner.context)
  let #(_, claim) = turns.take(owner.context, title)
  assert string.contains(claim, "missing usage instructions")
  assert card(owner, id).claim_no == 3
}

pub fn change_requests_resume_the_same_card_once_until_attempts_end_test() -> Nil {
  use owner <- with_owner
  let #(id, title, worker) = begin(owner, policy(owner, 2, []))
  deliver(owner, worker)
  let #(reviewer, header, _) = review(owner, id)
  turns.finish(
    owner.context,
    reviewer,
    header <> "\nChanges\nFAIL totals\nFeedback: add the refunds",
  )
  // Two hubs see the same verdict; a restarted one has only the database.
  parallel(owner)
  parallel(owner)
  assert card(owner, id).claim_no == 2
  let #(second, claim) = turns.take(owner.context, title)
  assert string.contains(claim, "add the refunds")
  assert !turns.claimable(owner.context, title)
  turns.finish(owner.context, second, "Test result: refunds added.")
  settle.pass(owner.context)
  // The verdict on the first revision cannot approve the second.
  let #(again, next, _) = review(owner, id)
  assert next != header
  verdict(owner, again, next, "Changes", "round the totals")
  assert card(owner, id).status == tasks.Ready
  assert card(owner, id).claim_no == 2
  assert string.contains(stop_reason(owner, id), "attempt limit")
  let body = shown(owner, id)
  assert string.contains(body, "add the refunds")
  assert string.contains(body, "Test result: refunds added.")
  due.pass(owner.context)
  settle.pass(owner.context)
  assert card(owner, id).claim_no == 2
}

fn costs(body: String) -> List(Int) {
  let decoder = decode.at(["cost_micro"], decode.int)
  let assert Ok(found) =
    json.parse(body, decode.at(["attempts"], decode.list(decoder)))
  found
}

fn total(body: String) -> Int {
  let assert Ok(found) = json.parse(body, decode.at(["cost_micro"], decode.int))
  found
}

pub fn failed_attempts_are_charged_once_and_the_budget_stops_work_test() -> Nil {
  use owner <- with_owner
  let #(id, title, worker) = begin(owner, policy(owner, 5, []))
  let priced = fn(price) {
    Owner(
      ..owner,
      context: Context(..owner.context, turn_costs: fn(ids) {
        Ok(list.map(ids, fn(turn) { #(turn, usage.TurnCost(price, 0)) }))
      }),
    )
  }
  let assert #(200, _) =
    support.call(owner.context, worker, worker.token, "fail", "fail", [
      #("code", json.string("engine_stopped")),
    ])
  settle.pass(owner.context)
  due.pass(owner.context)
  let #(second, _) = turns.take(owner.context, title)
  deliver(owner, second)
  let #(reviewer, header, _) = review(owner, id)
  verdict(priced(100), reviewer, header, "Changes", "add the refunds")
  // Failed worker, submitted worker and its reviewer: each turn once.
  let body = shown(priced(100), id)
  assert card(owner, id).claim_no == 3
  assert list.take(costs(body), 2) == [100, 200]
  assert total(body) == 400
  let #(_, _) = turns.take(owner.context, title)
  settle.pass(priced(400).context)
  let stopped = priced(400)
  assert card(owner, id).status == tasks.Blocked
  assert string.contains(stop_reason(stopped, id), "budget")
}

pub fn a_deadline_stops_the_running_attempt_test() -> Nil {
  use owner <- with_owner
  let #(id, _, _) = begin(owner, policy(owner, 3, []))
  let late =
    Context(..owner.context, clock: identity.clock(fn() { 4_000_000_000 }))
  settle.pass(late)
  assert card(owner, id).status == tasks.Blocked
  assert string.contains(stop_reason(owner, id), "deadline")
  assert block_code(owner, id) == Some("review_deadline")
}

pub fn a_revoked_owner_receives_no_delivery_test() -> Nil {
  use owner <- with_owner
  let #(id, _, worker) = begin(owner, policy(owner, 3, script()))
  deliver(owner, worker)
  let #(reviewer, header, _) = review(owner, id)
  turns.finish(
    owner.context,
    reviewer,
    header <> "\nApprove\nPASS totals\nFeedback: correct",
  )
  settle.pass(
    Context(..owner.context, may_start: fn(_) { Error(people.PersonDisabled) }),
  )
  assert card(owner, id).status == tasks.Review
  assert string.contains(stop_reason(owner, id), "no longer authorized")
  assert string.contains(
    shown(owner, id),
    "\"review_stop\":{\"note\":\"review: starter no longer authorized\",\"code\":\"review_unauthorized\"}",
  )
}

pub fn manual_mode_and_a_fixed_policy_test() -> Nil {
  use owner <- with_owner
  let manual =
    Owner(
      ..owner,
      context: Context(..owner.context, autonomy: autonomy.Reversible),
    )
  let #(status, body) = add(manual, "Export", policy(owner, 3, []))
  assert status != 200
  assert string.contains(body, "agent_review")
  let #(id, _, _) = begin(owner, policy(owner, 3, []))
  let #(edited, _) =
    post(owner, "/" <> id <> "/edit", [
      #("title", json.string("Export")),
      #("body", json.string("No review.")),
    ])
  assert edited != 200
  assert card(owner, id).body == policy(owner, 3, [])
}

const operation =
  "{\"owner\":\"shop\",\"repo\":\"prices\",\"repository_id\":42,\"base\":\"main\",\"base_sha\":\"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\",\"head_sha\":\"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb\",\"pull\":7,\"workflows\":[99]}"

fn observe(
  owner: Owner,
  id: String,
  worker: Turn,
  outcome: String,
  feedback: List(change_revision.Feedback),
) -> Nil {
  let person = "person/" <> owner.id
  let assert Ok(change) = task_changes.current(owner.database, person)
  let assert Ok(pin) = change_github.pin(id, operation)
  let state =
    change_revision.encode(
      id,
      operation,
      pin,
      change_revision.first(7, pin),
      worker.id,
      Some(Evidence([Check(99, 5, outcome)], feedback)),
    )
  let assert Ok(_) =
    task_changes.save(owner.database, person, id, change.version, state)
  Nil
}

pub fn a_linked_change_needs_passing_checks_from_the_same_attempt_test() -> Nil {
  use owner <- with_owner
  let #(id, title, worker) = begin(owner, policy(owner, 9, []))
  let assert Ok(_) =
    task_changes.pin(owner.database, "person/" <> owner.id, id, operation)
  let rework = fn(worker: Turn, result: String, expected: String) {
    turns.finish(owner.context, worker, "Test result: " <> result)
    settle.pass(owner.context)
    settle.pass(owner.context)
    let #(next, claim) = turns.take(owner.context, title)
    assert string.contains(claim, "call task_change")
    assert string.contains(claim, expected)
    next
  }
  observe(owner, id, worker, "failure", [])
  let second = rework(worker, "one", "failed check: workflow 99, run 5")
  // The first attempt's observation says nothing about this one.
  let third = rework(second, "two", "no change evidence from this attempt")
  observe(owner, id, third, "success", [Feedback(3, 8, "CHANGES_REQUESTED")])
  let fourth = rework(third, "three", "changes requested in review 3")
  observe(owner, id, fourth, "success", [])
  turns.finish(owner.context, fourth, "Test result: four")
  settle.pass(owner.context)
  let #(reviewer, header, prompt) = review(owner, id)
  assert string.contains(
    prompt,
    "Change: https://github.com/shop/prices/pull/7 at head bbbb",
  )
  // A verdict for a different revision cannot approve this submission.
  verdict(owner, reviewer, header <> "0", "Approve", "correct")
  assert card(owner, id).status == tasks.Review
  assert string.contains(stop_reason(owner, id), "stale")
}

pub fn a_revoked_owner_stops_running_work_test() -> Nil {
  use owner <- with_owner
  let #(id, _, _) = begin(owner, policy(owner, 3, []))
  settle.pass(
    Context(..owner.context, may_start: fn(_) { Error(people.PersonDisabled) }),
  )
  assert card(owner, id).status == tasks.Blocked
  assert string.contains(stop_reason(owner, id), "no longer authorized")
  assert block_code(owner, id) == Some("review_unauthorized")
}

pub fn a_recovered_claim_cannot_open_after_the_deadline_test() -> Nil {
  use owner <- with_owner
  let title = support.fresh("recover")
  let assert #(200, created) = add(owner, title, policy(owner, 1, []))
  let id = board.text(created, ["task", "id"])
  let assert Ok(_) =
    tasks.claim(
      owner.context.tasks,
      "person/" <> owner.id,
      id,
      "agent/" <> owner.id,
      support.fresh("claim"),
      60,
      Some("agent"),
    )
  let late =
    Context(..owner.context, clock: identity.clock(fn() { 4_000_000_000 }))
  due.pass(late)
  assert !turns.claimable(owner.context, title)
  assert card(owner, id).status == tasks.Blocked
  assert string.contains(stop_reason(owner, id), "deadline")
  assert block_code(owner, id) == Some("review_deadline")
}

pub fn a_personal_author_gets_the_delivery_contract_test() -> Nil {
  use owner <- with_owner
  let title = support.fresh("contract")
  let assert #(200, _) = add(owner, title, policy(owner, 2, script()))
  due.pass(owner.context)
  let #(_, prompt) = turns.take(owner.context, title)
  assert string.contains(prompt, "Evidence required for agent review")
  assert string.contains(prompt, "Usage:")
}

pub fn a_rewritten_artifact_name_is_refused_test() -> Nil {
  use owner <- with_owner
  let #(status, _) =
    add(
      owner,
      "Export",
      policy(owner, 3, [#("artifact", json.string("dist/report.py"))]),
    )
  assert status != 200
}
