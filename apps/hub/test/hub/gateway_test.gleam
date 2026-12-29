//// The way to the receiver of `send`, against a server on this computer.

import gleam/bytes_tree
import gleam/erlang/process
import gleam/http/request
import gleam/http/response
import gleam/int
import gleam/option.{Some}
import gleam/string
import hub/context.{Context}
import hub/gateway
import hub/send_support
import mist

fn serve(
  status: Int,
  reply: String,
  received: process.Subject(String),
) -> String {
  let port = process.new_subject()
  let assert Ok(_) =
    mist.new(fn(req: request.Request(mist.Connection)) {
      process.send(received, req.path)
      response.new(status)
      |> response.set_body(mist.Bytes(bytes_tree.from_string(reply)))
    })
    |> mist.port(0)
    |> mist.bind("127.0.0.1")
    |> mist.after_start(fn(number, _, _) { process.send(port, number) })
    |> mist.start
  let assert Ok(number) = process.receive(port, within: 5000)
  "http://127.0.0.1:" <> int.to_string(number)
}

/// No schema says which of its fields the model may see.
pub fn the_reply_of_the_receiver_stays_in_the_hub_test() -> Nil {
  let send = fn(status: Int) -> Result(String, gateway.SendError) {
    let receiver =
      gateway.http(serve(status, "customer SECRET", process.new_subject()))
    receiver.post("{}")
  }
  assert send(200) == Ok("sent")
  assert send(500) == Error(gateway.OtherStatus(500))
}

pub fn a_yes_does_not_follow_the_receiver_to_another_path_test() -> Nil {
  use hub <- send_support.hub(Ok("sent"))
  let received = process.new_subject()
  let url = serve(200, "", received)
  let at = fn(path) {
    Context(..hub.context, send: Some(gateway.http(url <> path)))
  }
  let context = at("/first")
  let #(session, turn, card) = send_support.asked(context)
  let assert #(200, _) =
    send_support.answer(context, session, turn.id, card, "approve")
  let turn = send_support.resume(context, session)
  let changed =
    send_support.send(at("/other"), turn, "c1", send_support.arguments)
  assert process.receive(received, 0) == Error(Nil)
  assert string.contains(send_support.content(changed), "not sent")
}
