//// Servers that want the key of the person who asks.

import approvals
import gleam/json
import gleam/option
import gleam/string
import hub/mcp/tools_support.{Works}
import hub/send_record
import hub/send_support

fn publish(hub: tools_support.Hub) -> Nil {
  tools_support.text("ask")
  |> string.replace("\"shared\"", "\"personal\"")
  |> tools_support.publish(hub, _)
}

pub fn without_a_key_of_the_person_nothing_is_sent_test() -> Nil {
  use hub <- tools_support.hub(Works)
  publish(hub)
  let #(_, turn) = send_support.claimed(hub.context)
  let connects =
    "the person who asks connects their own account of "
    <> hub.server
    <> " in Kumoren"
  let words = json.to_string(json.string(hub.server <> "/find"))
  let found =
    tools_support.ask(hub, turn, "q", "find_tools", [#("text", words)])
  assert string.contains(
    send_support.content(found),
    hub.server <> "/find (works after " <> connects <> "): Finds a customer",
  )
  let call = tools_support.call(hub, turn, _, _, "{}")
  let refusal = "not sent: it works after " <> connects
  assert send_support.content(call("c1", "find")) == refusal
  // Nobody is asked about a call that cannot go out.
  assert send_support.content(call("c2", "drop")) == refusal
  assert approvals.find_question(hub.db, send_record.request_id(turn.id, "c2"))
    == Ok(option.None)
  assert tools_support.sends(hub) == 0
}
