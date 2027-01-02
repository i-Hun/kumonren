//// The original answerer and linked-chat notices of shared-card questions,
//// and the visible limit of the cross-conversation inbox.

import approval_erasure
import approval_rules
import approvals
import audit
import exception
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/string
import hub/api_session_support as browser
import hub/approval_api
import hub/autonomy
import hub/delegation_support as turns
import hub/mattermost_support as chat
import hub/mcp/tools_support.{type Hub}
import hub/named_approvers
import hub/send_support
import hub/support
import hub/team_board_support.{type World, World} as board
import hub/team_question_support as questions
import identity
import mattermost
import people
import storage

fn with_critical_card(run: fn(Hub, World) -> Nil) -> Nil {
  use tools <- tools_support.hub_at(autonomy.Full, tools_support.Works, fn(_) {
    Nil
  })
  use world <- board.with_world
  let context = support.with_sandboxes(tools.context)
  let hub = tools_support.Hub(..tools, context:)
  tools_support.publish(hub, tools_support.text("ask_alone"))
  run(hub, World(..world, context:))
}

pub fn a_shared_card_question_keeps_its_unavailable_principal_test() -> Nil {
  use hub, world <- with_critical_card
  let lead = turns.lead_of_bo(world)
  let principal = world.bo.id
  let assert Ok(#(owner, _)) = approval_api.owner_of(hub.context, lead.turn.id)
  assert owner == principal
  let assert Ok(grant) =
    identity.read_turn_token(
      hub.context.turn_key,
      hub.context.clock,
      token: lead.turn.token,
    )
  let assert Ok(Nil) =
    people.disable(hub.context.people, person_id: principal, by: audit.Engine)
  use <- exception.defer(fn() {
    let assert Ok(Nil) =
      people.enable(hub.context.people, person_id: principal, by: audit.Engine)
    let _ = board.act(world, lead.task, "cancel", [])
    Nil
  })

  let request_id = support.fresh("critical")
  let tool = hub.server <> "/drop"
  assert named_approvers.ask(
      hub.context,
      request_id:,
      call_id: request_id,
      grant:,
      tool:,
      arguments: "{}",
      person: principal,
      asking: [tool],
    )
    == Ok(Nil)
  assert approval_rules.asked_of(hub.database, request_id)
    == Ok(list.sort([people.local_user.id, principal], string.compare))
}

pub fn a_shared_card_question_is_announced_without_named_rules_test() -> Nil {
  use hub, world <- with_critical_card
  assert approval_rules.list(hub.database) == Ok([])
  let chats =
    chat.Hub(
      context: hub.context,
      store: mattermost.postgres(hub.database, mattermost.on_mattermost),
      database: hub.database,
      sent: process.new_subject(),
      reads: process.new_subject(),
    )
  let member = chat.Person(..chat.person(), id: world.bo.id)
  let assert Ok(code) = mattermost.issue_code(chats.store, member.id)
  chat.pass(chats, member, [chat.post(member, "link " <> code)])
  let _ = chat.said(chats, member)

  let lead = turns.lead(world)
  use <- exception.defer(fn() {
    let _ = board.act(world, lead.task, "cancel", [])
    Nil
  })
  assert tools_support.call(
      hub,
      lead.turn,
      "critical",
      "drop",
      "{\"name\":\"synthetic record\"}",
    )
    == send_support.waiting
  let assert #(200, _) = send_support.wait(hub.context, lead.turn)
  chat.pass(chats, member, [])
  let assert [notice] = chat.said(chats, member)
  assert string.contains(notice, hub.server <> "/drop")
  assert !string.contains(notice, "synthetic record")
  chat.pass(chats, member, [])
  assert chat.said(chats, member) == []
}

pub fn the_inbox_limit_counts_visible_questions_in_oldest_first_order_test() -> Nil {
  use sent <- send_support.hub(Ok("delivered"))
  let #(context, reviewer, person_id) =
    browser.company(sent.context, "Reviewer")
  let name = support.fresh("Own conversation")
  let request =
    support.post(
      "/api/v1/sessions/" <> support.fresh("own") <> "/messages",
      "",
      support.fresh("open"),
      [#("text", json.string(name))],
    )
    |> browser.with_cookie(reviewer.cookie)
    |> browser.with_key(reviewer.form_key)
  let assert #(202, _) = support.send(context, request)
  let #(own, _) = turns.take(context, name)
  let #(_, other) = send_support.claimed(sent.context)
  use <- exception.defer(fn() {
    let assert Ok(Nil) = {
      use tx <- storage.transaction(sent.database, fn(failure) { failure })
      approval_erasure.erase(tx, [own.id, other.id])
    }
    Nil
  })

  let ask = fn(turn_id) {
    let request_id = support.fresh("question")
    let assert Ok(approvals.Waiting(_)) =
      approvals.request(
        approvals.postgres(sent.database),
        mode: approvals.AlwaysAsk,
        request_id:,
        turn_id:,
        tool: "db/write",
        arguments: "{}",
        approvers: [person_id],
        ttl_seconds: 600,
      )
    request_id
  }
  list.each(list.repeat(Nil, 200), fn(_) {
    let _ = ask(own.id)
    Nil
  })
  let first = ask(other.id)
  let ids =
    decode.at(["approvals"], decode.list(decode.at(["id"], decode.string)))
  assert json.parse(questions.inbox(context, reviewer), ids) == Ok([first])

  let later = list.map(list.repeat(Nil, 200), fn(_) { ask(other.id) })
  assert json.parse(questions.inbox(context, reviewer), ids)
    == Ok(list.take([first, ..later], 200))
}
