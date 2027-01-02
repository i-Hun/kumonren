import engine/hub_client.{type Call, Call}
import engine/protocol
import gleam/erlang/process
import gleam/list

fn call(path: String) -> Call {
  Call(path:, token: "t", key: "k", body: "{}", timeout_ms: 1)
}

pub fn a_refused_version_is_told_in_a_sentence_and_passed_on_test() -> Nil {
  use #(code, sentence) <- list.each([
    #(
      "protocol_too_new",
      "the hub is older than this engine: waiting for its upgrade",
    ),
    #(
      "protocol_too_old",
      "this engine is older than the hub supports: upgrade the engine",
    ),
  ])
  let log = process.new_subject()
  let answer = Ok(#(503, "{\"error\":\"" <> code <> "\"}"))
  let send = protocol.noticing(fn(_) { answer }, process.send(log, _))
  assert protocol.refused(answer)
  assert send(call("/internal/v1/turns/claim")) == answer
  assert process.receive(log, 0) == Ok(sentence)
  assert send(call("/internal/v1/turns/a/renew")) == answer
  assert process.receive(log, 0) == Ok(sentence)
  assert send(call("/internal/v1/turns/a/model-calls")) == answer
  assert process.receive(log, 0) == Error(Nil)
}

pub fn another_answer_is_no_matter_of_versions_test() -> Nil {
  use answer <- list.each([
    Ok(#(204, "")),
    Ok(#(503, "{\"error\":\"try_again\"}")),
    Ok(#(409, "{\"error\":\"protocol_too_old\"}")),
  ])
  let log = process.new_subject()
  let send = protocol.noticing(fn(_) { answer }, process.send(log, _))
  assert !protocol.refused(answer)
  assert send(call("/internal/v1/turns/claim")) == answer
  assert process.receive(log, 0) == Error(Nil)
}
