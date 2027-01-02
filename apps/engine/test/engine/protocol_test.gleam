import agent_loop
import engine/fake_hub
import engine/hub_client.{type Call, Call}
import engine/personal_script
import engine/protocol
import engine/send_tool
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

const too_new = Ok(#(503, "{\"error\":\"protocol_too_new\"}"))

const too_old = Ok(#(503, "{\"error\":\"protocol_too_old\"}"))

fn one_shot(
  name: String,
  replies: List(fake_hub.Reply),
  expected: send_tool.Answer,
) -> Nil {
  let calls = process.new_subject()
  let answers = process.new_subject()
  list.each(replies, process.send(answers, _))
  let send = fn(call) {
    process.send(calls, call)
    let assert Ok(answer) = process.receive(answers, 0)
    answer
  }
  let tool = agent_loop.tool_call("one", name, "{}")
  assert send_tool.request(send, personal_script.claimed, tool, whole: False)
    == expected
  let assert Ok(first) = process.receive(calls, 0)
  let assert [_, ..rest] = replies
  list.each(rest, fn(_) {
    assert process.receive(calls, 0) == Ok(first)
  })
}

pub fn one_shot_calls_retry_only_version_refusals_test() -> Nil {
  use name <- list.each(["machine_command", "browser_click"])
  let done = Ok(#(200, "{\"state\":\"done\",\"content\":\"sent\"}"))
  one_shot(name, [too_new, too_old, done], send_tool.Done("sent"))
  let unknown = send_tool.Failed(send_tool.unknown_text)
  one_shot(name, [too_old, too_new, too_old], unknown)
  use unclear <- list.each([
    Ok(#(503, "{\"error\":\"try_again\"}")),
    Ok(#(503, "{\"detail\":\"protocol_too_new\"}")),
    fake_hub.no_reply,
  ])
  one_shot(name, [unclear], unknown)
  one_shot(name, [too_new, unclear], unknown)
}
