//// The way to the receiver of `send`, against a server on this computer.

import gleam/bytes_tree
import gleam/erlang/process
import gleam/http/request
import gleam/http/response
import gleam/int
import hub/gateway
import mist

fn serve(status: Int, reply: String) -> String {
  let port = process.new_subject()
  let assert Ok(_) =
    mist.new(fn(_: request.Request(mist.Connection)) {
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
    gateway.http(serve(status, "customer SECRET"))("{}")
  }
  assert send(200) == Ok("sent")
  assert send(500) == Error(gateway.OtherStatus(500))
}
