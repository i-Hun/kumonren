//// What the tests of paid media share: a meter that tells what it was asked,
//// and a fake server that speaks real HTTP on this computer.

import gleam/bit_array
import gleam/bytes_tree
import gleam/erlang/process.{type Subject}
import gleam/http
import gleam/http/response
import gleam/int
import gleam/list
import gleam/string
import mist
import models
import models/ports

pub type Step {
  Reserved(maximum_micro: Int, turn_limit_micro: Int)
  Sent
  Described(String)
  Settled(cost_micro: Int)
  Refunded(code: String)
}

pub fn meter(
  steps: Subject(Step),
  reserving: Result(Nil, ports.MeterError),
  sending: Result(Nil, ports.MeterError),
) -> models.Meter {
  ports.Meter(
    reserve: fn(request) {
      process.send(
        steps,
        Reserved(request.maximum_micro, request.turn_limit_micro),
      )
      reserving
    },
    mark_sent: fn(_, _) {
      process.send(steps, Sent)
      sending
    },
    settle: fn(_, used) {
      process.send(steps, Settled(used.cost_micro))
      Ok(Nil)
    },
    refund: fn(_, code) { process.send(steps, Refunded(code)) },
    sent_age_ms: fn(_) { Ok(0) },
    replay: ports.InOrder,
  )
}

/// What was done so far, and forgets it.
pub fn made(steps: Subject(Step)) -> List(Step) {
  case process.receive(steps, within: 0) {
    Ok(step) -> [step, ..made(steps)]
    Error(Nil) -> []
  }
}

/// Status, headers and body of one answer.
pub type Answered =
  #(Int, List(#(String, String)), BitArray)

pub fn answered(status: Int, body: String) -> Answered {
  #(status, [], <<body:utf8>>)
}

/// A server that gives these answers one after another, the last one again and
/// again, and tells the method and path and the body of each request.
pub fn server(
  answers: List(Answered),
  got: Subject(#(String, String)),
) -> String {
  let port = process.new_subject()
  let next = script(answers)
  let assert Ok(_) =
    mist.new(fn(request) {
      let assert Ok(request) = mist.read_body(request, 20_000_000)
      let assert Ok(body) = bit_array.to_string(request.body)
      let method = http.method_to_string(request.method) |> string.uppercase
      process.send(got, #(method <> " " <> request.path, body))
      let #(status, headers, body) =
        process.call(next, 1000, fn(reply) { reply })
      list.fold(headers, response.new(status), fn(answer, header) {
        response.set_header(answer, header.0, header.1)
      })
      |> response.set_body(mist.Bytes(bytes_tree.from_bit_array(body)))
    })
    |> mist.bind("127.0.0.1")
    |> mist.port(0)
    |> mist.after_start(fn(bound, _, _) { process.send(port, bound) })
    |> mist.start
  let assert Ok(bound) = process.receive(port, within: 2000)
  "http://127.0.0.1:" <> int.to_string(bound) <> "/v1"
}

fn script(answers: List(Answered)) -> Subject(Subject(Answered)) {
  let started = process.new_subject()
  process.spawn(fn() {
    let asked = process.new_subject()
    process.send(started, asked)
    answer_each(asked, answers)
  })
  let assert Ok(asked) = process.receive(started, within: 1000)
  asked
}

fn answer_each(
  asked: Subject(Subject(Answered)),
  answers: List(Answered),
) -> Nil {
  let assert [first, ..rest] = answers
  process.receive_forever(asked) |> process.send(first)
  case rest {
    [] -> answer_each(asked, answers)
    _ -> answer_each(asked, rest)
  }
}

/// The method and path of each request so far.
pub fn paths(got: Subject(#(String, String))) -> List(String) {
  case process.receive(got, within: 0) {
    Ok(#(path, _)) -> [path, ..paths(got)]
    Error(Nil) -> []
  }
}
