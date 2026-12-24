//// Decisions about calls, asked with the bytes that agentgateway sends. The
//// constant messages come from the official Python library for its
//// `ext_mcp.proto`.

import gleam/bit_array
import gleam/erlang/process
import mcp_hub/decide_call/ext_mcp
import mcp_hub/ports.{Calls}
import protobuf

const check_request = "/agentgateway.dev.ext_mcp.ExtMcp/CheckRequest"

const check_response = "/agentgateway.dev.ext_mcp.ExtMcp/CheckResponse"

/// Server `crm`, method `tools/call`, tool `find`, token `tok`.
const known_question =
  "0a0363726d120a746f6f6c732f63616c6c1a100a0e0a05746f6b656e12051a03746f6b221e7b226e616d65223a2266696e64222c22617267756d656e7473223a7b7d7d2a060a01781201ff"

const known_no = "1a100801120c756e6b6e6f776e5f746f6f6c"

const yes = <<0x0a, 0>>

fn bytes(hex: String) -> BitArray {
  let assert Ok(bytes) = bit_array.base16_decode(hex)
  bytes
}

/// The holder of `tok` may call `find` of `crm` and nothing else.
fn calls() -> ports.Calls(String) {
  Calls(
    caller: fn(token) {
      case token {
        "tok" -> Ok("ada")
        "old" -> Error(ports.TurnOver)
        "db down" -> Error(ports.CallUndecided)
        "defect" -> Error(ports.CallDefect("secret detail"))
        _ -> Error(ports.NotSignedIn)
      }
    },
    may_call: fn(person, server, tool) {
      case person, server, tool {
        "ada", "crm", "find" -> Ok(Nil)
        _, _, _ -> Error(ports.UnknownTool)
      }
    },
  )
}

fn ask(message: BitArray) -> Result(BitArray, Int) {
  ext_mcp.answer(calls(), fn(_) { Nil }, check_request, message)
}

fn question(
  servers: List(String),
  method: String,
  params: String,
  token: String,
) -> BitArray {
  let value = protobuf.message([protobuf.text(3, token)])
  let entry =
    protobuf.message([protobuf.text(1, "token"), protobuf.bytes(2, value)])
  protobuf.message([
    protobuf.texts(1, servers),
    protobuf.text(2, method),
    protobuf.bytes(3, protobuf.bytes(1, entry)),
    protobuf.text(4, params),
  ])
}

fn no(code: String) -> Result(BitArray, Int) {
  Ok(protobuf.bytes(
    3,
    protobuf.message([protobuf.number(1, 1), protobuf.text(2, code)]),
  ))
}

const find = "{\"name\":\"find\",\"arguments\":{}}"

pub fn a_known_call_passes_test() -> Nil {
  assert ask(bytes(known_question)) == Ok(yes)
  assert question(["crm"], "tools/call", find, "tok") |> ask == Ok(yes)
}

pub fn an_unknown_tool_or_server_is_a_no_test() -> Nil {
  let wipe = "{\"name\":\"wipe\"}"
  assert ask(question(["crm"], "tools/call", wipe, "tok"))
    == Ok(bytes(known_no))
  assert ask(question(["mail"], "tools/call", find, "tok"))
    == no("unknown_tool")
}

pub fn a_token_that_proves_nothing_is_a_no_test() -> Nil {
  let with = fn(token) { ask(question(["crm"], "tools/call", find, token)) }
  assert with("") == no("unauthorized")
  assert with("forged") == no("unauthorized")
  assert with("old") == no("turn_over")
  assert with("db down") == no("try_again")
}

pub fn only_a_call_of_one_tool_is_decided_test() -> Nil {
  assert ask(question(["crm"], "tools/list", "{}", "tok"))
    == no("method_not_allowed")
  assert ask(question(["crm"], "completion/complete", find, "tok"))
    == no("method_not_allowed")
  assert ask(question([], "tools/call", find, "tok")) == no("invalid_call")
  assert ask(question(["crm", "mail"], "tools/call", find, "tok"))
    == no("invalid_call")
  assert ask(question(["crm"], "tools/call", "{\"name\":1}", "tok"))
    == no("invalid_call")
  assert ask(question(["crm"], "tools/call", "", "tok")) == no("invalid_call")
}

pub fn the_client_does_not_see_the_detail_of_a_defect_test() -> Nil {
  let reported = process.new_subject()
  assert ext_mcp.answer(
      calls(),
      process.send(reported, _),
      check_request,
      question(["crm"], "tools/call", find, "defect"),
    )
    == no("internal")
  assert process.receive(reported, 0) == Ok("secret detail")
}

/// A status that is not OK: the gateway takes it as a no.
pub fn a_message_that_is_not_a_question_has_no_answer_test() -> Nil {
  assert ask(<<0x0a, 5, 1>>) == Error(3)
  // No token at all, and a method that is not text.
  assert ask(protobuf.text(2, "tools/call")) == Error(3)
  assert ask(protobuf.bytes(2, <<0xff>>)) == Error(3)
}

pub fn a_result_passes_and_other_procedures_do_not_exist_test() -> Nil {
  let other = fn(path) { ext_mcp.answer(calls(), fn(_) { Nil }, path, <<>>) }
  assert other(check_response) == Ok(yes)
  assert other("/agentgateway.dev.ext_mcp.ExtMcp/Other") == Error(12)
}
