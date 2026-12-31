//// Assertions common to the Slack and Telegram stand-ins.

import gleam/http.{Get, Put}
import gleam/json
import gleam/list
import gleam/string
import gleam/time/timestamp
import hub/context.{type Context}
import hub/mattermost_shared_support.{type Shared}
import hub/shared_chats_api
import hub/support.{type Turn}
import people.{Person}
import sessions
import wisp/simulate

pub const neutral =
  "I cannot answer you here. Open Kumonren in your browser to see why."

pub fn future() -> Int {
  let #(seconds, _) =
    timestamp.system_time() |> timestamp.to_unix_seconds_and_nanoseconds
  seconds + 120
}

pub fn listed(shared: Shared, context: Context) -> String {
  let response =
    shared_chats_api.show(
      simulate.request(Get, "/"),
      context,
      Person(..people.local_user, id: shared.admin),
      [],
    )
  assert response.status == 200
  simulate.read_body(response)
}

pub fn allow(shared: Shared, context: Context) -> Nil {
  let response =
    shared_chats_api.put_channel(
      simulate.request(Put, "/")
        |> simulate.json_body(json.object([#("allowed", json.bool(True))])),
      context,
      Person(..people.local_user, id: shared.admin),
      [shared.room.id],
    )
  assert response.status == 204
  Nil
}

pub fn restricted(context: Context, turn: Turn, claim_body: String) -> Nil {
  assert string.contains(claim_body, "\"sandbox\":null")
  assert string.contains(claim_body, "\"tools\":[]")
  // The engine reads its own journal to take the turn over, and nothing else.
  let #(status, journal) =
    support.call(context, turn, turn.token, "history", support.fresh("key"), [])
  assert #(status, journal) == #(200, "{\"entries\":[]}")
  list.each(["list-results", "files", "images", "wait"], fn(route) {
    assert support.call(
        context,
        turn,
        turn.token,
        route,
        support.fresh("key"),
        [],
      ).0
      == 403
  })
  list.each(
    ["recall", "session_search", "call_tool", "chat_message", "ask"],
    fn(tool) {
      assert support.call(
          context,
          turn,
          turn.token,
          "send",
          support.fresh("key"),
          [
            #("call_id", json.string(support.fresh("call"))),
            #("tool", json.string(tool)),
            #("arguments", json.string("{}")),
          ],
        ).0
        == 403
    },
  )
}

pub fn finish(context: Context, turn: Turn, text: String) -> Nil {
  assert support.call(context, turn, turn.token, "finish", "finish", [
      #(
        "answer",
        json.string(json.to_string(json.object([#("text", json.string(text))]))),
      ),
      #("private_draft", json.string("private draft must not be sent")),
    ]).0
    == 200
  Nil
}

pub fn fail(context: Context, turn: Turn) -> Nil {
  let assert Ok(_) =
    sessions.fail_turn(
      context.turns,
      turn_id: turn.id,
      claim_number: 1,
      code: "budget_exhausted",
    )
  Nil
}
