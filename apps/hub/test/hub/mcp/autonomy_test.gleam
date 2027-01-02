//// What a person is asked at each level of autonomy, and what stays
//// when nobody is asked.

import audit
import gleam/dict
import gleam/json
import gleam/list
import gleam/option
import gleam/string
import hub/action_log_support
import hub/autonomy.{type Autonomy, Critical, Full, Read, Reversible}
import hub/context.{Context, McpTools}
import hub/gateway
import hub/mcp/tools_support.{type Hub, Breaks, Hub, Works}
import hub/send_record
import hub/send_support
import hub/support.{type Turn}
import sessions

fn hub_at(level: Autonomy, run: fn(Hub) -> Nil) -> Nil {
  tools_support.hub_at(level, Works, fn(_) { Nil }, run)
}

/// `drop` deletes a customer.
fn drop(hub: Hub, turn: Turn, id: String) -> #(Int, String) {
  tools_support.call(hub, turn, id, "drop", "{\"id\":7}")
}

pub fn each_level_asks_about_its_calls_alone_test() -> Nil {
  use #(level, mark, waits) <- list.each([
    #(Full, "ask", False),
    #(Full, "ask_alone", True),
    #(Critical, "ask", False),
    #(Critical, "ask_alone", True),
    #(Reversible, "ask", False),
    #(Reversible, "ask_alone", True),
    #(Read, "ask", True),
    #(Read, "ask_alone", True),
  ])
  use hub <- hub_at(level)
  tools_support.publish(hub, tools_support.text(mark))
  let #(_, turn) = send_support.claimed(hub.context)
  let reply = drop(hub, turn, "c1")
  assert { reply == send_support.waiting } == waits
  assert tools_support.sends(hub)
    == case waits {
      True -> 0
      False -> 1
    }
  let describe =
    tools_support.ask(hub, turn, "c2", "describe_tool", [
      #("tool", "\"" <> hub.server <> "/drop\""),
    ])
    |> send_support.content
  assert string.contains(describe, "a person has to allow") == waits
}

/// Nobody is asked, and still the call goes once, stops with its turn and is in the
/// action log with its person and the level.
pub fn a_call_that_nobody_allowed_goes_once_and_is_recorded_test() -> Nil {
  use hub <- hub_at(Full)
  tools_support.publish(hub, tools_support.text("ask_alone"))
  let before = action_log_support.mark(hub.database)
  let #(session_id, turn) = send_support.claimed(hub.context)
  tools_support.unattended(hub.database, session_id)
  assert send_support.content(drop(hub, turn, "c1")) == "worked"
  assert send_support.content(drop(hub, turn, "c1")) == "worked"
  assert tools_support.sends(hub) == 1
  assert send_support.cards(hub.context, session_id) == []
  let entries = action_log_support.after(hub.database, before)
  use name <- list.each(["mcp.started", "mcp.finished"])
  let assert [entry] =
    action_log_support.named(entries, name)
    |> action_log_support.targeting(send_record.request_id(turn.id, "c1"))
  assert entry.action.on_behalf_of == option.Some("local")
  assert dict.get(entry.action.facts, "tool")
    == Ok(audit.Code(hub.server <> "/drop"))
  assert dict.get(entry.action.facts, "autonomy") == Ok(audit.Code("full"))
}

pub fn a_stopped_turn_makes_no_call_without_a_question_test() -> Nil {
  use hub <- hub_at(Full)
  let #(session_id, turn) = send_support.claimed(hub.context)
  let assert Ok(_) =
    sessions.stop_turn(hub.context.turns, session_id:, turn_id: turn.id)
  let assert #(409, _) = drop(hub, turn, "c1")
  assert tools_support.sends(hub) == 0
}

/// The tools of a list share a file when nobody is asked about any of them.
pub fn a_list_of_any_calls_is_ready_at_once_test() -> Nil {
  use hub <- hub_at(Full)
  tools_support.publish(hub, tools_support.text("ask_alone"))
  let #(session, turn) = send_support.claimed(hub.context)
  tools_support.unattended(hub.database, session)
  let line = fn(tool) {
    "{\"tool\":\"" <> hub.server <> "/" <> tool <> "\",\"arguments\":{}}"
  }
  let lines = line("find") <> "\n" <> line("drop")
  let assert #(200, "{\"state\":\"ready\",\"content\":\"\"}") =
    support.call(hub.context, turn, turn.token, "send", "call", [
      #("call_id", json.string("c1")),
      #("tool", json.string("call_tools")),
      #("arguments", json.string(lines)),
    ])
  Nil
}

/// Whoever was asked decides, although a hub with a higher level goes on.
pub fn a_no_counts_after_the_level_went_up_test() -> Nil {
  use hub <- hub_at(Read)
  let #(_, turn) =
    tools_support.decided(hub, "c1", "{\"id\":7}", "deny", fn() { Nil })
  let higher = Hub(..hub, context: Context(..hub.context, autonomy: Full))
  assert string.contains(
    send_support.content(drop(higher, turn, "c1")),
    "denied",
  )
  assert tools_support.sends(hub) == 0
}

/// A hub with a lower level answers the gateway.
pub fn a_call_is_not_sent_when_the_level_went_down_test() -> Nil {
  use hub <- hub_at(Read)
  // The one that the engine asked has the higher level, and its catalog.
  let assert option.Some(mcp) = hub.context.mcp
  let catalog = autonomy.catalog(hub.database, Full)
  let context =
    Context(
      ..hub.context,
      autonomy: Full,
      mcp: option.Some(McpTools(..mcp, catalog:)),
    )
  let higher = Hub(..hub, context:)
  let #(session, turn) = send_support.claimed(context)
  tools_support.unattended(hub.database, session)
  assert string.contains(
    send_support.content(drop(higher, turn, "c1")),
    "not sent: the hub refused it",
  )
  assert tools_support.sends(hub) == 0
  assert send_support.cards(hub.context, session) == []
}

pub fn a_text_goes_out_without_a_question_test() -> Nil {
  use hub <- send_support.hub(Ok("delivered"))
  let context = Context(..hub.context, autonomy: Full)
  let #(session, turn) = send_support.claimed(context)
  tools_support.unattended(hub.database, session)
  let send = fn(context) {
    send_support.send(context, turn, "c1", send_support.arguments)
  }
  assert send_support.content(send(context)) == "delivered"
  // A repeat finds the record, also in a hub that asks again.
  assert send_support.content(send(context)) == "delivered"
  assert send_support.content(send(hub.context)) == "delivered"
  let assert [body] = send_support.received(hub.sends)
  assert string.contains(body, "\"arguments\":{\"text\":\"hello\"}")
  assert string.contains(body, send_record.request_id(turn.id, "c1"))
  assert send_support.cards(context, session) == []
}

pub fn a_text_cannot_be_taken_back_so_the_middle_level_asks_test() -> Nil {
  use hub <- send_support.hub(Ok("delivered"))
  let context = Context(..hub.context, autonomy: Reversible)
  let #(_, turn) = send_support.claimed(context)
  assert send_support.send(context, turn, "c1", send_support.arguments)
    == send_support.waiting
  assert send_support.received(hub.sends) == []
}

pub fn a_lost_reply_is_unknown_and_not_sent_again_test() -> Nil {
  use hub <- send_support.hub(Error(gateway.OtherStatus(500)))
  let context = Context(..hub.context, autonomy: Full)
  let #(session, turn) = send_support.claimed(context)
  tools_support.unattended(hub.database, session)
  let send = fn() {
    send_support.send(context, turn, "c1", send_support.arguments)
  }
  assert string.contains(send_support.content(send()), "outcome unknown")
  assert string.contains(send_support.content(send()), "outcome unknown")
  assert list.length(send_support.received(hub.sends)) == 1
}

pub fn a_no_to_a_text_counts_after_the_level_went_up_test() -> Nil {
  use hub <- send_support.hub(Ok("delivered"))
  let #(session, turn, card) = send_support.asked(hub.context)
  let assert #(200, _) =
    send_support.answer(hub.context, session, turn.id, card, "deny")
  let turn = send_support.resume(hub.context, session)
  let higher = Context(..hub.context, autonomy: Full)
  assert string.contains(
    send_support.content(send_support.send(
      higher,
      turn,
      "c1",
      send_support.arguments,
    )),
    "denied",
  )
  assert send_support.received(hub.sends) == []
}

pub fn a_lost_answer_of_a_server_is_unknown_test() -> Nil {
  use hub <- tools_support.hub_at(Full, Breaks, fn(_) { Nil })
  let #(session, turn) = send_support.claimed(hub.context)
  tools_support.unattended(hub.database, session)
  assert string.contains(
    send_support.content(drop(hub, turn, "c1")),
    "outcome unknown",
  )
  assert string.contains(
    send_support.content(drop(hub, turn, "c1")),
    "outcome unknown",
  )
  assert tools_support.sends(hub) == 1
}
