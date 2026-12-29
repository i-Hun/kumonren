//// A named approver who is not the person of the conversation is told in their
//// chat that a call waits for them.

import approval_rules
import approvals
import exception
import gleam/list
import gleam/option.{Some}
import gleam/string
import hub/context.{Context}
import hub/mattermost/approver_notice
import hub/mattermost/poller
import hub/mattermost_support.{type Hub, type Person}
import hub/send_support
import hub/support.{type Turn}
import mattermost
import sessions

/// A hub with a chat where some rule exists, as without one nobody but the
/// person of a conversation is ever asked.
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
  let assert Ok(_) =
    approvals.decide(
      approvals.postgres(hub.database),
      request_id: id,
      person: ann.id,
      action_digest: digest(hub, id),
      decision: approvals.Deny,
    )
  assert notices(link(hub, ann)) == []
}

pub fn the_person_of_the_conversation_gets_no_notice_test() -> Nil {
  use hub <- chat
  let owner =
    mattermost_support.Person(..mattermost_support.person(), id: "local")
  let _ = link(hub, owner)
  let _ = asked(hub, ["local"])
  assert told(hub, owner) == []
  let _ = mattermost.unlink(hub.store, "local")
  Nil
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
  let assert Some(bot) = context.mattermost
  approver_notice.tell(context, bot, fn() { False })
  let assert [_] = told(hub, ann)
  Nil
}
