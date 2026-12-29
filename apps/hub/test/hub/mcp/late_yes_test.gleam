//// For calls to an MCP server, a yes that comes after the
//// deadline, or after the right is gone, sends nothing.

import approvals
import gleam/erlang/process
import gleam/option.{None, Some}
import gleam/string
import hub/context.{Context}
import hub/held_call
import hub/mcp/bindings
import hub/mcp/caller
import hub/mcp/tools_support.{type Hub, Hub, Works}
import hub/send_record
import hub/send_support
import hub/support
import mcp_hub

pub fn the_same_tool_at_another_address_has_no_yes_test() -> Nil {
  use hub <- tools_support.hub(Works)
  let #(_, turn) = tools_support.allowed(hub, "c1", "{}")
  tools_support.move(hub)
  let changed = tools_support.call(hub, turn, "c1", "drop", "{}")
  assert tools_support.sends(hub) == 0
  assert string.contains(send_support.content(changed), "not sent")
}

pub fn the_gateway_cannot_use_a_yes_after_a_route_change_test() -> Nil {
  use hub <- tools_support.hub_that(Works, tools_support.move)
  let #(_, turn) = tools_support.allowed(hub, "c1", "{}")
  let changed = tools_support.call(hub, turn, "c1", "drop", "{}")
  assert tools_support.sends(hub) == 0
  assert string.contains(send_support.content(changed), "not sent")
}

pub fn the_locked_route_check_preserves_the_unused_answer_and_has_no_receipt_test() -> Nil {
  use hub <- tools_support.hub(Works)
  let #(_, turn) = tools_support.allowed(hub, "c1", "{}")
  let assert Some(mcp) = hub.context.mcp
  let assert Ok(#(grant, who)) = caller.verified(hub.context, turn.token)
  let id = send_record.request_id(grant.turn_id, "c1")
  let assert Ok(Some(question)) = approvals.find_question(hub.database, id)
  let call =
    held_call.Call(grant, "c1", hub.server <> "/drop", question.arguments)
  tools_support.move(hub)
  let check = bindings.lock_route(
    hub.context,
    _,
    call,
    who,
    mcp.keys,
    mcp_hub.ask,
    "http://crm/mcp",
    None,
  )
  assert held_call.begin_checked(
      hub.context,
      call,
      held_call.Allowed(id, who.person),
      check,
    )
    == Error(held_call.Stored(approvals.Denied))
  assert approvals.find_question(hub.database, id) == Ok(Some(question))
  assert approvals.find_send(hub.database, grant.turn_id, "c1") == Ok(None)
  assert tools_support.sends(hub) == 0
}

pub fn a_free_call_cannot_change_address_on_its_way_to_the_gateway_test() -> Nil {
  use hub <- tools_support.hub_that(Works, tools_support.move)
  let #(_, turn) = send_support.claimed(hub.context)
  let changed = tools_support.call(hub, turn, "c1", "find", "{}")
  assert tools_support.sends(hub) == 0
  assert string.contains(send_support.content(changed), "not sent")
}

pub fn the_gateway_rechecks_the_person_before_spending_a_yes_test() -> Nil {
  use hub <- tools_support.hub(Works)
  let #(_, turn) = tools_support.allowed(hub, "c1", "{}")
  let gone = Context(..hub.context, is_active: fn(_) { Ok(False) })
  let approve = fn(context) {
    tools_support.approve(
      Hub(..hub, context:),
      turn.token,
      hub.server <> "/drop",
      "{\"_meta\":{\"kumonren.dev/call\":\"c1\"},\"arguments\":{}}",
      mcp_hub.ask,
    )
  }
  assert approve(gone) == Error(mcp_hub.TurnOver)
  assert approve(hub.context) == Ok(mcp_hub.approved)
}

pub fn a_yes_after_the_deadline_sends_nothing_test() -> Nil {
  use hub <- tools_support.hub(Works)
  let context = Context(..hub.context, approval_seconds: 1)
  let hub = Hub(..hub, context:)
  let #(session, turn, card) = asked(hub)
  process.sleep(1200)
  assert send_support.answer(context, session, turn.id, card, "approve")
    == #(409, "{\"error\":\"approval_expired\"}")
  let turn = send_support.resume(context, session)
  assert string.contains(
    send_support.content(tools_support.call(hub, turn, "c1", "drop", "{}")),
    "deadline",
  )
  assert tools_support.sends(hub) == 0
}

pub fn a_yes_after_the_right_is_gone_sends_nothing_test() -> Nil {
  use hub <- tools_support.hub(Works)
  let #(session, turn, card) = asked(hub)
  let gone = Context(..hub.context, is_active: fn(_) { Ok(False) })
  let assert #(200, _) =
    send_support.answer(gone, session, turn.id, card, "approve")
  // Claimed with the right in place, as by an engine that was already at work
  // when the right went.
  let turn = send_support.resume(hub.context, session)
  let denied =
    tools_support.call(Hub(..hub, context: gone), turn, "c1", "drop", "{}")
  assert send_support.content(denied)
    == "not sent: the right to do this is gone"
  assert tools_support.sends(hub) == 0
}

/// A turn that waits with one card for a call of `drop`.
fn asked(hub: Hub) -> #(String, support.Turn, send_support.Card) {
  let #(session, turn) = send_support.claimed(hub.context)
  let assert #(200, "{\"state\":\"waiting\"}") =
    tools_support.call(hub, turn, "c1", "drop", "{}")
  let assert #(200, _) = send_support.wait(hub.context, turn)
  let assert [card] = send_support.cards(hub.context, session)
  #(session, turn, card)
}
