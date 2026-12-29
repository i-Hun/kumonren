import gleam/json
import gleam/option.{None, Some}
import gleam/string
import hub/autonomy
import hub/context.{Context}
import hub/gateway.{Gateway}
import hub/mcp/tools_support
import hub/send_support
import hub/stalls
import hub/support
import hub/turn_progress_test as journal
import sessions
import turn_progress as progress

pub fn takeover_replays_a_finished_free_call_without_sending_it_again_test() -> Nil {
  use hub <- tools_support.hub(tools_support.Works)
  let #(session, old) = send_support.claimed(hub.context)
  let arguments =
    "{\"tool\":\"" <> hub.server <> "/find\",\"arguments\":{\"b\":1,\"a\":2}}"
  let call =
    json.object([
      #("id", json.string("c1")),
      #("name", json.string("call_tool")),
      #("arguments", json.string(arguments)),
    ])
  let events =
    json.preprocessed_array([
      json.object([
        #("kind", json.string("user")),
        #("text", json.string("task")),
      ]),
      json.object([
        #("kind", json.string("assistant")),
        #("text", json.string("")),
        #("tool_calls", json.preprocessed_array([call])),
      ]),
      json.object([
        #("kind", json.string("started")),
        #("call_id", json.string("c1")),
      ]),
    ])
  let assert #(200, _) =
    support.call(hub.context, old, old.token, "events", "start", [
      #("events", events),
    ])
  let send = fn(turn: support.Turn) {
    support.call(hub.context, turn, turn.token, "send", "call", [
      #("call_id", json.string("c1")),
      #("tool", json.string("call_tool")),
      #("arguments", json.string(arguments)),
    ])
  }
  assert send_support.content(send(old)) == "worked"
  // The engine died before journaling the result the hub already saved.
  let check = fn() {
    progress.check(
      hub.database,
      old.id,
      1,
      progress.Policy(0, 0, 1, 60),
      stalls.review,
    )
  }
  assert check() == Ok(Nil)
  assert check() == Ok(Nil)
  assert support.states(hub.context, session) == [sessions.Running]
  assert send(old) == #(409, "{\"error\":\"claim_lost\"}")
  let next = send_support.resume(hub.context, session)
  assert next.id == old.id
  // Recovery knows the call finished, not whether this route may read it.
  tools_support.move(hub)
  assert string.contains(send_support.content(send(next)), "not sent")
  tools_support.publish(hub, tools_support.text("ask"))
  let content = send_support.content(send(next))
  assert content == "worked"
  let result =
    json.object([
      #("kind", json.string("tool_result")),
      #("call_id", json.string("c1")),
      #("content", json.string(content)),
    ])
  let assert #(200, _) =
    support.call(hub.context, next, next.token, "events", "result", [
      #("events", json.preprocessed_array([result])),
    ])
  assert progress.warning(hub.database, next.id) == Ok(None)
  assert tools_support.sends(hub) == 1
}

pub fn takeover_rechecks_the_receiver_of_a_finished_free_send_test() -> Nil {
  use hub <- send_support.hub(Ok("delivered"))
  let context = Context(..hub.context, autonomy: autonomy.Full)
  let #(session, old) = send_support.claimed(context)
  tools_support.unattended(hub.database, session)
  let send = fn(context, turn) {
    send_support.send(context, turn, "c1", send_support.arguments)
  }
  journal.write(
    context,
    old,
    "start",
    journal.start("send", send_support.arguments),
  )
  assert send_support.content(send(context, old)) == "delivered"
  journal.inspect(context, old, 1)
  journal.inspect(context, old, 1)
  assert support.states(context, session) == [sessions.Running]
  assert send(context, old) == #(409, "{\"error\":\"claim_lost\"}")
  let next = send_support.resume(context, session)
  assert next.id == old.id
  let assert Some(receiver) = context.send
  let moved = Gateway(..receiver, url: "http://other/send")
  let changed = Context(..context, send: Some(moved))
  assert string.contains(send_support.content(send(changed, next)), "not sent")
  assert send_support.content(send(context, next)) == "delivered"
  let assert [_] = send_support.received(hub.sends)
  journal.write(context, next, "result", [
    journal.result_event("c1", "delivered"),
  ])
  assert progress.warning(hub.database, next.id) == Ok(None)
}
