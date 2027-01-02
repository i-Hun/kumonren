//// Approval notices for named approvers and for the owner of a running card.

import approval_rules
import approvals
import audit
import exception
import gleam/float
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import gleam/time/duration
import gleam/time/timestamp
import hub/company_people
import hub/context.{Context}
import hub/delegation_support as turns
import hub/mattermost/approver_notice
import hub/mattermost/poller
import hub/mattermost_card_receipt_test as receipt
import hub/mattermost_support.{type Hub, type Person}
import hub/named_approvers
import hub/send_support
import hub/support.{type Turn}
import hub/team_board/shared
import hub/team_board/start
import identity
import mattermost
import sessions
import task_priority
import task_threads
import tasks

/// A hub with a linked-chat surface on an installation using named rules.
fn chat(run: fn(Hub) -> Nil) -> Nil {
  use hub <- mattermost_support.hub
  let tool = support.fresh("server") <> "/write"
  let assert Ok(Nil) =
    approval_rules.put(
      hub.database,
      tool:,
      approvers: ["someone"],
      person: "local",
    )
  use <- exception.defer(fn() {
    let assert Ok(_) = approval_rules.remove(hub.database, tool)
  })
  run(hub)
}

/// A question for these people about a call in a conversation of `local`.
fn asked(hub: Hub, approvers: List(String)) -> String {
  asked_about(hub, approvers, "db/write", "{\"secret\":\"salary\"}")
}

fn asked_about(
  hub: Hub,
  approvers: List(String),
  tool: String,
  arguments: String,
) -> String {
  let #(_, turn) = send_support.claimed(hub.context)
  question(hub, turn, approvers, tool, arguments)
}

fn question(
  hub: Hub,
  turn: Turn,
  approvers: List(String),
  tool: String,
  arguments: String,
) -> String {
  let id = support.fresh("send")
  let assert Ok(approvals.Waiting(_)) =
    approvals.request(
      approvals.postgres(hub.database),
      mode: approvals.AlwaysAsk,
      request_id: id,
      turn_id: turn.id,
      tool:,
      arguments:,
      approvers:,
      ttl_seconds: 600,
    )
  id
}

/// What the approver is told at one pass.
fn told(hub: Hub, person: Person) -> List(String) {
  mattermost_support.pass(hub, person, [])
  mattermost_support.said(hub, person)
}

fn digest(hub: Hub, id: String) -> String {
  let assert Ok(Some(question)) = approvals.find_question(hub.database, id)
  question.action_digest
}

/// A chat account that is linked by its own message, as in life: the bot knows
/// the channel from it. The answer is what the bot said at that pass.
fn link(hub: Hub, person: Person) -> List(String) {
  let assert Ok(code) = mattermost.issue_code(hub.store, person.id)
  let post = mattermost_support.post(person, "link " <> code)
  mattermost_support.pass(hub, person, [post])
  mattermost_support.said(hub, person)
}

fn notices(said: List(String)) -> List(String) {
  list.filter(said, string.contains(_, "waits for your approval"))
}

pub fn a_named_approver_is_told_once_test() -> Nil {
  use hub <- chat
  let ann = mattermost_support.person()
  let _ = link(hub, ann)
  let _ = asked(hub, [ann.id])
  let assert [notice] = told(hub, ann)
  assert string.contains(notice, "A call waits for your approval:")
  assert string.contains(notice, "```\ndb/write\nFor: Local user")
  assert string.contains(notice, "Approvals page of the web before ")
  // The arguments are shown on the web only.
  assert !string.contains(notice, "salary")
  assert told(hub, ann) == []
}

pub fn an_approver_who_links_a_chat_later_is_told_test() -> Nil {
  use hub <- chat
  let ann = mattermost_support.person()
  let _ = asked(hub, [ann.id])
  assert told(hub, ann) == []
  // The pass that reads the link tells them already.
  let assert [_] = notices(link(hub, ann))
  assert told(hub, ann) == []
}

pub fn an_answered_question_is_not_told_test() -> Nil {
  use hub <- chat
  let ann = mattermost_support.person()
  let id = asked(hub, [ann.id])
  deny(hub, ann, id)
  assert notices(link(hub, ann)) == []
}

fn with_link(hub: Hub, owner: Person, run: fn() -> Nil) -> Nil {
  use <- exception.defer(fn() {
    let assert Ok(Nil) = mattermost.unlink(hub.store, owner.id)
  })
  let _ = link(hub, owner)
  let assert Ok(Some(_)) = mattermost.chat_of(hub.store, owner.id)
  run()
}

fn deny(hub: Hub, owner: Person, id: String) -> Nil {
  let assert Ok(_) =
    approvals.decide(
      approvals.postgres(hub.database),
      request_id: id,
      person: owner.id,
      action_digest: digest(hub, id),
      decision: approvals.Deny,
    )
  Nil
}

pub fn the_person_of_the_conversation_gets_no_notice_test() -> Nil {
  use hub <- chat
  let owner =
    mattermost_support.Person(..mattermost_support.person(), id: "local")
  use <- with_link(hub, owner)
  let id = asked(hub, ["local"])
  use <- exception.defer(fn() { deny(hub, owner, id) })
  assert told(hub, owner) == []
}

pub fn the_others_are_told_when_the_person_is_named_too_test() -> Nil {
  use hub <- chat
  let ann = mattermost_support.person()
  let _ = link(hub, ann)
  let _ = asked(hub, ["local", ann.id])
  let assert [_] = told(hub, ann)
  Nil
}

pub fn a_list_of_calls_names_its_tools_test() -> Nil {
  use hub <- chat
  let ann = mattermost_support.person()
  let _ = link(hub, ann)
  let list = "@route:x\n2 calls.\n1. db/write\n   id: 1\n2. db/read"
  let _ = asked_about(hub, [ann.id], "call_tools", list)
  let assert [notice] = told(hub, ann)
  assert string.contains(notice, "```\ndb/write, db/read\nFor: ")
}

pub fn a_call_of_a_stopped_turn_is_not_announced_test() -> Nil {
  use hub <- chat
  let ann = mattermost_support.person()
  let _ = link(hub, ann)
  let #(session, turn) = send_support.claimed(hub.context)
  let _ = question(hub, turn, [ann.id], "db/write", "{}")
  let assert Ok(_) =
    sessions.stop_turn(hub.context.turns, session_id: session, turn_id: turn.id)
  assert told(hub, ann) == []
}

pub fn a_notice_that_did_not_go_is_sent_at_a_later_pass_test() -> Nil {
  use hub <- chat
  let ann = mattermost_support.person()
  let _ = link(hub, ann)
  let _ = asked(hub, [ann.id])
  poller.pass(
    mattermost_support.with_mattermost(hub, [], [], fn(_, _) {
      Error(mattermost.refused(500))
    }),
  )
  let assert [_] = told(hub, ann)
  Nil
}

pub fn a_person_who_may_not_work_is_not_told_test() -> Nil {
  use hub <- chat
  let ann = mattermost_support.person()
  let _ = link(hub, ann)
  let _ = asked(hub, [ann.id])
  let shut = Context(..hub.context, is_active: fn(_) { Ok(False) })
  assert told(mattermost_support.Hub(..hub, context: shut), ann) == []
}

pub fn a_pass_that_lost_its_hold_sends_nothing_test() -> Nil {
  use hub <- chat
  let ann = mattermost_support.person()
  let _ = link(hub, ann)
  let _ = asked(hub, [ann.id])
  let context =
    mattermost_support.with_mattermost(hub, [], [], fn(_, _) {
      panic as "sent without the hold"
    })
  let assert [bot] = context.chats
  approver_notice.tell(context, bot, fn() { False })
  let assert [_] = told(hub, ann)
  Nil
}

type Source {
  Card
  ChatAfterCard
}

/// Start only this owner's card, without dispatching other tests' ready cards.
fn with_turn(
  source: Source,
  run: fn(Hub, Person, identity.Grant) -> Nil,
) -> Nil {
  use base <- mattermost_support.hub
  let context =
    Context(
      ..support.with_sandboxes(base.context),
      approval_seconds: support.configuration().approval_seconds,
    )
  let hub = mattermost_support.Hub(..base, context:)
  let person = company_people.someone(hub.database, "Card owner")
  let owner =
    mattermost_support.Person(..mattermost_support.person(), id: person.id)
  let board = shared.personal(context, owner.id, audit.Person(owner.id))
  let id = support.fresh("nightly")
  let assert Ok(tasks.Applied) =
    tasks.create_card(
      board.store,
      board_id: shared.id(board),
      task_id: id,
      title: id,
      body: "",
      acceptance: shared.acceptance(board, Some("agent")),
      parents: [],
      assignee: Some("agent"),
      model: Some(context.model),
      chat_model: None,
      priority: task_priority.normal,
    )
  use <- exception.defer(fn() {
    let assert Ok(_) = tasks.cancel(board.store, shared.id(board), id)
    Nil
  })
  let assert Ok(card) = shared.get(board, id)
  let assert Ok(tasks.Applied) = start.run(board, owner.id, card, 0)
  let #(opening, _) = turns.take(context, id)
  let assert Ok([binding]) = task_threads.active(hub.database, opening.id)
  let turn = case source {
    Card -> opening
    ChatAfterCard -> {
      mattermost_support.finish(hub, opening)
      let text = support.fresh("follow-up")
      let assert Ok(_) =
        context.accept_message(binding.session_id, text, text, owner.id)
      let #(later, _) = turns.take(context, text)
      assert later.id != opening.id
      later
    }
  }
  use <- exception.defer(fn() { mattermost_support.finish(hub, turn) })
  let assert Ok(grant) =
    identity.verify_turn_token(
      context.turn_key,
      context.clock,
      turn.token,
      turn.id,
    )
  assert grant.session_id == binding.session_id
  run(hub, owner, grant)
}

const private_marker = "private-argument-196"

fn ask_owner(
  hub: Hub,
  owner: Person,
  grant: identity.Grant,
  run: fn(approvals.Question) -> Nil,
) -> Nil {
  let id = support.fresh("question")
  let tool = support.fresh("server") <> "/write"
  let assert Ok(Nil) =
    named_approvers.ask(
      hub.context,
      request_id: id,
      call_id: "call",
      grant:,
      tool:,
      arguments: "{\"secret\":\"" <> private_marker <> "\"}",
      person: owner.id,
      asking: [tool],
    )
  use <- exception.defer(fn() { deny(hub, owner, id) })
  let question = mattermost_support.open_card(hub, grant.turn_id)
  assert question.request_id == id
  run(question)
}

fn check_ttl(question: approvals.Question, expected: Int) -> Nil {
  let assert Ok(expires) = timestamp.parse_rfc3339(question.expires_at)
  let left = timestamp.difference(timestamp.system_time(), expires)
  let seconds = duration.to_seconds(left)
  assert float.absolute_value(seconds -. int.to_float(expected)) <. 2.0
}

pub fn a_card_question_waits_one_day_by_default_test() -> Nil {
  use hub, owner, grant <- with_turn(Card)
  use question <- ask_owner(hub, owner, grant)
  check_ttl(question, 86_400)
}

pub fn a_card_question_keeps_a_longer_configured_wait_test() -> Nil {
  use hub, owner, grant <- with_turn(Card)
  let context = Context(..hub.context, approval_seconds: 172_800)
  let hub = mattermost_support.Hub(..hub, context:)
  use question <- ask_owner(hub, owner, grant)
  check_ttl(question, 172_800)
}

pub fn chat_after_a_card_in_the_same_session_keeps_the_short_wait_test() -> Nil {
  use hub, owner, grant <- with_turn(ChatAfterCard)
  use question <- ask_owner(hub, owner, grant)
  check_ttl(question, hub.context.approval_seconds)
}

pub fn the_owner_is_told_once_about_a_question_of_their_card_test() -> Nil {
  use hub, owner, grant <- with_turn(Card)
  use <- with_link(hub, owner)
  use question <- ask_owner(hub, owner, grant)
  let assert [notice] = told(hub, owner)
  assert string.contains(notice, "A call waits for your approval:")
  assert string.contains(notice, question.tool)
  assert string.contains(notice, "Approvals page of the web before ")
  assert !string.contains(notice, private_marker)
  assert told(hub, owner) == []
}

pub fn switching_to_telegram_does_not_repeat_a_card_approval_notice_test() -> Nil {
  use hub, owner, grant <- with_turn(Card)
  use <- with_link(hub, owner)
  use context, other, switch <- receipt.with_chat_switch(hub, owner)
  use question <- ask_owner(hub, owner, grant)
  poller.pass(context)
  let assert [notice] = mattermost_support.said(hub, owner)
  assert string.contains(notice, question.tool)

  switch()
  poller.pass(context)
  assert mattermost_support.said(hub, other) == []
}

pub fn chat_after_a_card_in_the_same_session_sends_no_owner_notice_test() -> Nil {
  use hub, owner, grant <- with_turn(ChatAfterCard)
  use <- with_link(hub, owner)
  use _ <- ask_owner(hub, owner, grant)
  assert told(hub, owner) == []
  assert told(hub, owner) == []
}
