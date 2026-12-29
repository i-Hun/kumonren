import gleam/dynamic/decode
import gleam/http.{Delete, Put}
import gleam/json
import gleam/option.{type Option, None, Some}
import hub/context.{type Context}
import hub/support.{type Turn}
import sessions
import wisp/simulate

fn path(id: String) -> String {
  "/api/v1/sessions/" <> id
}

fn send(context: Context, id: String, text: String) -> Nil {
  let request =
    support.post(path(id) <> "/messages", support.access_token, text, [
      #("text", json.string(text)),
    ])
  assert support.send(context, request).0 == 202
}

fn cancel(context: Context, id: String, sequence: String) -> #(Int, String) {
  simulate.request(Delete, path(id) <> "/messages/" <> sequence)
  |> simulate.header("authorization", "Bearer " <> support.access_token)
  |> support.send(context, _)
}

fn reorder(
  context: Context,
  id: String,
  sequences: List(Int),
) -> #(Int, String) {
  simulate.request(Put, path(id) <> "/queue")
  |> simulate.header("authorization", "Bearer " <> support.access_token)
  |> simulate.json_body(
    json.object([#("sequences", json.array(sequences, json.int))]),
  )
  |> support.send(context, _)
}

fn poll(context: Context, turn: Turn) -> List(Int) {
  let assert #(200, body) =
    support.call(context, turn, turn.token, "steering", "poll", [])
  let assert Ok(ids) =
    json.parse(
      body,
      decode.at(["messages"], decode.list(decode.at(["sequence"], decode.int))),
    )
  ids
}

fn states(context: Context, id: String) -> List(#(Bool, Bool, Option(Bool))) {
  let message = {
    use waiting <- decode.field("waiting", decode.bool)
    use cancelled <- decode.field("cancelled", decode.bool)
    use read <- decode.field("correction_read", decode.optional(decode.bool))
    decode.success(#(waiting, cancelled, read))
  }
  let assert #(200, body) = support.read(context, id)
  let assert Ok(messages) =
    json.parse(body, decode.at(["messages"], decode.list(message)))
  messages
}

const taken = #(409, "{\"error\":\"message_taken\"}")

pub fn withdrawing_before_the_poll_allows_completion_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  support.drain(context)
  let id = support.fresh("session")
  let turn = support.claimed(context, id)
  send(context, id, "withdraw")
  assert states(context, id)
    == [#(False, False, None), #(True, False, Some(False))]
  assert cancel(context, id, "2") == #(200, "{}")
  assert states(context, id) == [#(False, False, None), #(False, True, None)]
  assert cancel(context, id, "2").0 == 200
  assert cancel(context, id, "1") == taken
  assert cancel(context, id, "9") == #(404, "{\"error\":\"unknown_message\"}")
  assert poll(context, turn) == []
  assert sessions.complete_turn(context.turns, turn.id, 1, "done", "")
    == Ok(sessions.Completed)
}

pub fn only_offered_messages_are_protected_until_recorded_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  support.drain(context)
  let id = support.fresh("session")
  let turn = support.claimed(context, id)
  send(context, id, "first")
  send(context, id, "second")
  assert reorder(context, id, [2]).0 == 422
  assert reorder(context, id, [2, 2]).0 == 422
  assert reorder(context, id, [2, 9]).0 == 404
  assert reorder(context, id, [3, 2]) == #(200, "{}")
  assert poll(context, turn) == [3, 2]
  let assert [_, #(False, False, Some(False)), #(False, False, Some(False))] =
    states(context, id)
  assert cancel(context, id, "2") == taken
  assert reorder(context, id, [2, 3]) == taken
  send(context, id, "late")
  assert cancel(context, id, "4").0 == 200
  let event = fn(sequence, text) {
    json.object([
      #("kind", json.string("user")),
      #("sequence", json.int(sequence)),
      #("text", json.string(text)),
    ])
  }
  let batch = [
    #(
      "events",
      json.preprocessed_array([event(3, "second"), event(2, "first")]),
    ),
  ]
  let record = fn() {
    support.call(context, turn, turn.token, "events", "record", batch)
  }
  assert record().0 == 200
  assert record().0 == 200
  assert poll(context, turn) == []
  assert cancel(context, id, "3") == taken
  assert sessions.complete_turn(context.turns, turn.id, 1, "done", "")
    == Ok(sessions.Completed)
  send(context, id, "next")
  let #(_, body) = support.claim_until(context, "next", 100)
  let assert Ok(past) =
    sessions.prior_exchanges(database, support.text_of(body, "turn_id"))
  assert past.exchanges == [#(1, ["Compare " <> id, "second", "first"], "done")]
}
