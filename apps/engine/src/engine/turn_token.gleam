//// The token that the hub gave with a turn lives for minutes, and a turn for
//// longer. Each renewal of the claim brings a new one; every later request, to
//// the hub and to the launcher, carries the newest. The hub gives one only to a
//// renewal that also carries the engine token.

import engine/http_reply.{type Reply}
import engine/hub_client.{type Call, type Send, Call}
import gleam/dynamic/decode
import gleam/erlang/process.{type Subject}
import gleam/json
import gleam/option.{type Option, None, Some}
import gleam/string

type Message {
  Current(Subject(String))
  Keep(String)
  Stop
}

const answer_ms = 5000

/// The extra headers of a call. Only a renewal carries the engine token.
pub fn proof(engine_token: String) -> fn(Call) -> List(#(String, String)) {
  fn(call: Call) {
    case string.ends_with(call.path, "/renew") {
      True -> [#("x-kumonren-engine-token", engine_token)]
      False -> []
    }
  }
}

/// Runs `work` with a way to the hub that puts the newest token in place of
/// the first one, and with that token for whoever sends it another way. The
/// token is kept in a process of its own, linked to the caller.
pub fn during(
  first: String,
  send: Send,
  work: fn(Send, fn() -> String) -> a,
) -> a {
  let ready = process.new_subject()
  let _ =
    process.spawn(fn() {
      let inbox = process.new_subject()
      process.send(ready, inbox)
      keep(inbox, first)
    })
  let inbox = process.receive_forever(ready)
  let current = fn() { process.call(inbox, answer_ms, Current) }
  let through = fn(call: Call) {
    case call.token == first {
      False -> send(call)
      True -> {
        let reply = send(Call(..call, token: current()))
        case renewed(call, reply) {
          Some(token) -> process.send(inbox, Keep(token))
          None -> Nil
        }
        reply
      }
    }
  }
  let result = work(through, current)
  process.send(inbox, Stop)
  result
}

fn keep(inbox: Subject(Message), token: String) -> Nil {
  case process.receive_forever(inbox) {
    Current(reply) -> {
      process.send(reply, token)
      keep(inbox, token)
    }
    Keep(newer) -> keep(inbox, newer)
    Stop -> Nil
  }
}

/// The token that the answer to a renewal brings. An older hub sends none, and
/// so does a hub that refuses a new one.
fn renewed(call: Call, reply: Reply) -> Option(String) {
  case string.ends_with(call.path, "/renew"), reply {
    True, Ok(#(200, body)) ->
      json.parse(body, decode.at(["token"], decode.string))
      |> option.from_result
    _, _ -> None
  }
}
