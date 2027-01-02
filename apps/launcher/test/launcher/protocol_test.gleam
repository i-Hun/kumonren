import ffi
import gleam/erlang/process
import gleam/list
import gleam/option.{None, Some}
import launcher/protocol

pub fn a_refused_version_is_told_in_a_sentence_and_passed_on_test() -> Nil {
  use #(status, code, sentence) <- list.each([
    #(
      503,
      "protocol_too_new",
      Some("the hub is older than this launcher: upgrade the hub"),
    ),
    #(
      503,
      "protocol_too_old",
      Some("this launcher is older than the hub supports: upgrade it"),
    ),
    #(503, "try_again", None),
    #(409, "protocol_too_old", None),
  ])
  let log = process.new_subject()
  let body = <<"{\"error\":\"":utf8, code:utf8, "\"}":utf8>>
  let answer: Result(#(Int, BitArray), ffi.HttpFailure) = Ok(#(status, body))
  assert protocol.noticing(answer, process.send(log, _)) == answer
  assert process.receive(log, 0) |> option.from_result == sentence
}
