//// Row 3 of ADR-0047 for a call of an MCP server: a yes that comes after the
//// deadline, or after the right is gone, sends nothing.

import gleam/erlang/process
import gleam/string
import hub/context.{Context}
import hub/mcp/tools_support.{type Hub, Hub, Works}
import hub/send_support
import hub/support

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
  assert tools_support.call(Hub(..hub, context: gone), turn, "c1", "drop", "{}")
    == #(409, "{\"error\":\"claim_lost\"}")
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
