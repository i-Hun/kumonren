//// A hub with a synthetic receiver that counts sends, and the steps of an
//// engine and of a person around one `send` call.

import gleam/dynamic/decode
import gleam/erlang/process.{type Subject}
import gleam/json
import gleam/option.{None, Some}
import hub/approval_api
import hub/context.{type Context, Context}
import hub/gateway
import hub/support.{type Turn}
import pog
import wisp.{type Request}

pub const arguments = "{\"text\":\"hello\"}"

pub type Sent {
  Sent(sends: Subject(String), context: Context, database: pog.Connection)
}

/// The receiver keeps the body of each request and answers as `reply`. The
/// connection is given back at the end: all tests share one process and the
/// server has few connections.
pub fn hub(
  reply: Result(String, gateway.SendError),
  run: fn(Sent) -> Nil,
) -> Nil {
  use database <- support.with_database
  let sends = process.new_subject()
  let receiver = fn(body) {
    process.send(sends, body)
    reply
  }
  let context =
    Context(
      ..support.hub(database, None),
      send: Some(gateway.Gateway("http://receiver/send", receiver)),
      approval_seconds: 600,
    )
  run(Sent(sends:, context:, database:))
}

pub fn received(sends: Subject(String)) -> List(String) {
  case process.receive(sends, within: 0) {
    Ok(body) -> [body, ..received(sends)]
    Error(Nil) -> []
  }
}

pub fn claimed(context: Context) -> #(String, Turn) {
  let session = support.fresh("send")
  #(session, support.claimed(context, session))
}

pub fn send(
  context: Context,
  turn: Turn,
  call_id: String,
  text: String,
) -> #(Int, String) {
  support.call(context, turn, turn.token, "send", "send", [
    #("call_id", json.string(call_id)),
    #("tool", json.string("send")),
    #("arguments", json.string(text)),
  ])
}

pub const waiting = #(200, "{\"state\":\"waiting\"}")

/// The text that the model gets.
pub fn content(reply: #(Int, String)) -> String {
  let assert #(200, body) = reply
  support.text_of(body, "content")
}

pub fn wait(context: Context, turn: Turn) -> #(Int, String) {
  support.call(context, turn, turn.token, "wait", "wait", [])
}

/// The next engine: it claims the turn of this session again.
pub fn resume(context: Context, session: String) -> Turn {
  let #(key, body) = support.claim_until(context, "Compare " <> session, 1000)
  support.Turn(
    id: support.text_of(body, "turn_id"),
    token: support.text_of(body, "token"),
    claim_key: key,
  )
}

pub type Card {
  Card(
    id: String,
    arguments: String,
    digest: String,
    expires_at: String,
    earlier_calls: approval_api.EarlierCalls,
  )
}

/// The cards that the person sees in the session.
pub fn cards(context: Context, session: String) -> List(Card) {
  let assert #(200, body) = support.read(context, session)
  cards_of(body)
}

/// The same from the answer to whoever read the conversation.
pub fn cards_of(body: String) -> List(Card) {
  let card = {
    use id <- decode.field("id", decode.string)
    use arguments <- decode.field("arguments", decode.string)
    use digest <- decode.field("action_digest", decode.string)
    use expires_at <- decode.field("expires_at", decode.string)
    use earlier <- decode.field("earlier_outcome_unknown", decode.bool)
    let earlier_calls = case earlier {
      True -> approval_api.OutcomeUnknown
      False -> approval_api.OutcomesKnown
    }
    decode.success(Card(id, arguments, digest, expires_at, earlier_calls))
  }
  let message = {
    use turn <- decode.field(
      "turn",
      decode.optional({
        use approval <- decode.optional_field(
          "approval",
          None,
          decode.map(card, Some),
        )
        decode.success(approval)
      }),
    )
    decode.success(option.flatten(turn))
  }
  let assert Ok(found) =
    json.parse(body, decode.at(["messages"], decode.list(message)))
  option.values(found)
}

pub fn answer(
  context: Context,
  session: String,
  turn_id: String,
  card: Card,
  decision: String,
) -> #(Int, String) {
  support.send(context, answer_request(session, turn_id, card, decision))
}

pub fn answer_request(
  session: String,
  turn_id: String,
  card: Card,
  decision: String,
) -> Request {
  let path =
    "/api/v1/sessions/"
    <> session
    <> "/turns/"
    <> turn_id
    <> "/approvals/"
    <> card.id
  support.post(path, support.access_token, "a", [
    #("decision", json.string(decision)),
    #("action_digest", json.string(card.digest)),
  ])
}

/// A turn that waits with one card.
pub fn asked(context: Context) -> #(String, Turn, Card) {
  let #(session, turn) = claimed(context)
  let assert #(200, "{\"state\":\"waiting\"}") =
    send(context, turn, "c1", arguments)
  let assert #(200, _) = wait(context, turn)
  let assert [card] = cards(context, session)
  #(session, turn, card)
}
