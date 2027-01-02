//// Decisions about calls, asked with the bytes that agentgateway sends. The
//// constant messages come from the official Python library for its
//// `ext_mcp.proto`.

import gleam/bit_array
import gleam/erlang/process
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import mcp_hub/catalog.{Entry, Everybody}
import mcp_hub/catalog_support
import mcp_hub/decide_call/ext_mcp
import mcp_hub/ports
import mcp_hub/vault
import protobuf

const check_request = "/agentgateway.dev.ext_mcp.ExtMcp/CheckRequest"

const check_response = "/agentgateway.dev.ext_mcp.ExtMcp/CheckResponse"

/// Server `crm`, method `tools/call`, tool `find`, token `tok`.
const known_question =
  "0a0363726d120a746f6f6c732f63616c6c1a470a350a06726f75746573122b1a2963726d3d687474703a2f2f6e6f7465732f6d6370206d61696c3d687474703a2f2f6d61696c2f6d63700a0e0a05746f6b656e12051a03746f6b221e7b226e616d65223a2266696e64222c22617267756d656e7473223a7b7d7d2a060a01781201ff"

const known_no =
  "1a220801121e6b756d6f6e72656e20726566757365643a20756e6b6e6f776e5f746f6f6c"

const yes = <<0x0a, 0>>

fn bytes(hex: String) -> BitArray {
  let assert Ok(bytes) = bit_array.base16_decode(hex)
  bytes
}

/// `ada`, who holds `tok`, is in the sales team and the company.
fn calls() -> ports.Calls {
  ports.Calls(
    caller: fn(token) {
      case token {
        "tok" -> Ok(#("ada", catalog_support.everything, None))
        "bob" -> Ok(#("bob", ["installation"], None))
        "old" -> Error(ports.TurnOver)
        "db down" -> Error(ports.CallUndecided)
        "defect" -> Error(ports.CallDefect("secret detail"))
        _ -> Error(ports.NotSignedIn)
      }
    },
    catalog: catalog_support.store(),
    keys: catalog_support.keys("https://crm.example/mcp"),
    approve: fn(_, _, _, mode, _) {
      case mode {
        catalog.Allow -> Ok(ports.Approved)
        catalog.Ask | catalog.AskAlone -> Ok(ports.NotApproved)
      }
    },
  )
}

fn ask_with(calls: ports.Calls, message: BitArray) -> Result(BitArray, Int) {
  ext_mcp.answer(calls, fn(_) { Nil }, check_request, message)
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
  protobuf.message([
    protobuf.texts(1, servers),
    protobuf.text(2, method),
    protobuf.bytes(3, metadata([#("token", token), #("routes", routes)])),
    protobuf.text(4, params),
  ])
}

/// The same from a gateway with these places.
fn call_of_crm(params: String, routes: String) -> BitArray {
  protobuf.message([
    protobuf.text(1, "crm"),
    protobuf.text(2, "tools/call"),
    protobuf.bytes(3, metadata([#("token", "tok"), #("routes", routes)])),
    protobuf.text(4, params),
  ])
}

/// Where the gateway sends each server, as its configuration says.
const routes = "crm=https://crm.example/mcp mail=http://mail:8080/mcp"

fn metadata(values: List(#(String, String))) -> BitArray {
  list.map(values, fn(value) {
    protobuf.bytes(
      1,
      protobuf.message([
        protobuf.text(1, value.0),
        protobuf.bytes(2, protobuf.text(3, value.1)),
      ]),
    )
  })
  |> protobuf.message
}

fn no(code: String) -> Result(BitArray, Int) {
  Ok(protobuf.bytes(
    3,
    protobuf.message([
      protobuf.number(1, 1),
      protobuf.text(2, "kumonren refused: " <> code),
    ]),
  ))
}

const find = "{\"name\":\"find_customer\",\"arguments\":{}}"

/// The yes for `crm`: its key in the header `authorization`.
const yes_with_key =
  "0a00221b0a190a0d617574686f72697a6174696f6e1208426561726572206b"

const notes =
  "{\"url\":\"http://notes/mcp\",\"protocol\":\"2026-07-28\",\"key\":\"shared\",\"description\":\"d\",\"tools\":[{\"name\":\"find\",\"description\":\"d\",\"input_schema\":{},\"output_schema\":{\"type\":\"string\"},\"mode\":\"allow\"}]}"

pub fn a_free_tool_passes_with_the_key_of_its_server_test() -> Nil {
  assert question(["crm"], "tools/call", find, "tok") |> ask
    == Ok(bytes(yes_with_key))
  // A server without a key, asked with the bytes of the gateway.
  let catalog =
    ports.Catalog(
      ..catalog_support.store(),
      entries: fn() { Ok([Entry("crm", "installation", Everybody)]) },
      body: fn(_) { Ok(Some(notes)) },
    )
  let keys = ports.Keys(..calls().keys, find: fn(_, _) { Ok(None) })
  assert ask_with(
      ports.Calls(..calls(), catalog:, keys:),
      bytes(known_question),
    )
    == Ok(yes)
}

pub fn an_unlisted_tool_cannot_probe_the_persons_connection_test() -> Nil {
  let looked_up = process.new_subject()
  let keys = calls().keys
  let keys =
    ports.Keys(..keys, find_grant: fn(server, person) {
      process.send(looked_up, server)
      keys.find_grant(server, person)
    })
  let personal = catalog_support.personal(catalog_support.crm)
  let catalog = catalog_support.store_of([#("crm", personal)])
  let ask = fn(names) {
    let caller = fn(_) { Ok(#("ada", catalog_support.everything, Some(names))) }
    let calls = ports.Calls(..calls(), keys:, catalog:, caller:)
    ask_with(calls, call_of_crm(find, "crm=personal:https://crm.example/mcp"))
  }
  assert ask(["crm/delete_customer", "mail/*"]) == no("unknown_tool")
  assert process.receive(looked_up, 0) == Error(Nil)
  let yes = ask(["crm/find_customer"])
  assert process.receive(looked_up, 0) == Ok("crm")
  assert ask(["crm/*"]) == yes
  assert process.receive(looked_up, 0) == Ok("crm")
}

pub fn an_unknown_tool_or_server_is_a_no_test() -> Nil {
  let wipe = "{\"name\":\"wipe\"}"
  assert ask(question(["crm"], "tools/call", wipe, "tok"))
    == Ok(bytes(known_no))
  assert ask(question(["other"], "tools/call", find, "tok"))
    == no("unknown_tool")
  // The team of `bob` has no such server.
  assert ask(question(["crm"], "tools/call", find, "bob")) == no("unknown_tool")
}

const delete = "{\"name\":\"delete_customer\",\"arguments\":{\"id\":7}}"

pub fn a_tool_that_asks_a_person_does_not_pass_by_itself_test() -> Nil {
  assert ask(question(["crm"], "tools/call", delete, "tok")) == no("needs_yes")
}

pub fn a_yes_of_a_person_lets_this_call_through_test() -> Nil {
  let asked = process.new_subject()
  let with = fn(answer, params) {
    let approve = fn(token, reference, params, mode, place) {
      process.send(asked, #(token, reference, params, mode, place))
      answer
    }
    ports.Calls(..calls(), approve:)
    |> ask_with(question(["crm"], "tools/call", params, "tok"))
  }
  assert with(Ok(ports.Approved), delete) == Ok(bytes(yes_with_key))
  assert process.receive(asked, 0)
    == Ok(#(
      "tok",
      "crm/delete_customer",
      delete,
      catalog.Ask,
      "https://crm.example/mcp",
    ))
  assert with(Ok(ports.NotApproved), delete) == no("needs_yes")
  // A person may have been asked before the tool stopped asking.
  assert with(Ok(ports.NotApproved), find) == no("needs_yes")
  assert with(Error(ports.CallUndecided), delete) == no("try_again")
  assert with(Error(ports.TurnOver), delete) == no("turn_over")
  assert with(Error(ports.CallDefect("secret detail")), delete)
    == no("internal")
}

/// A yes that is used up for a call that is not sent would be lost.
pub fn nobody_is_asked_for_a_yes_that_cannot_help_test() -> Nil {
  let asked = process.new_subject()
  let calls =
    ports.Calls(
      ..calls(),
      keys: catalog_support.keys("https://crm.example/old"),
      approve: fn(_, _, _, _, _) {
        process.send(asked, Nil)
        Ok(ports.Approved)
      },
    )
  assert ask_with(calls, question(["crm"], "tools/call", delete, "tok"))
    == no("internal")
  assert ask_with(calls, question(["crm"], "tools/call", find, "tok"))
    == no("internal")
  assert process.receive(asked, 0) == Error(Nil)
}

/// A new version may move a server to a host of somebody else.
pub fn a_key_goes_only_to_the_address_it_was_given_for_test() -> Nil {
  let moved =
    ports.Calls(
      ..calls(),
      keys: catalog_support.keys("https://crm.example/old"),
    )
  assert ask_with(moved, question(["crm"], "tools/call", find, "tok"))
    == no("internal")
  let assert Ok(other) = vault.vault("another secret of the vault, 32 bytes")
  let keys = ports.Keys(..calls().keys, vault: other)
  let locked = ports.Calls(..calls(), keys:)
  assert ask_with(locked, question(["crm"], "tools/call", find, "tok"))
    == no("internal")
}

pub fn a_token_that_proves_nothing_is_a_no_test() -> Nil {
  let with = fn(token) { ask(question(["crm"], "tools/call", find, token)) }
  assert with("") == no("unauthorized")
  assert with("forged") == no("unauthorized")
  assert with("old") == no("turn_over")
  assert with("db down") == no("try_again")
}

/// A key that cannot be read now is not "no key".
pub fn without_the_store_of_keys_nothing_passes_test() -> Nil {
  let keys =
    ports.Keys(..calls().keys, find: fn(_, _) { Error(ports.StoreUnavailable) })
  assert ask_with(
      ports.Calls(..calls(), keys:),
      question(["crm"], "tools/call", find, "tok"),
    )
    == no("try_again")
}

/// The catalog has a new address and the gateway still sends to the last one:
/// neither the key nor the arguments may go there.
pub fn a_gateway_with_an_old_address_gets_a_no_test() -> Nil {
  let with = fn(routes) { ask(call_of_crm(find, routes)) }
  assert with(routes) == Ok(bytes(yes_with_key))
  assert with("crm=https://old.example/mcp") == no("try_again")
  assert with("crm=https://crm.example/old") == no("try_again")
  assert with("mail=https://crm.example/mcp") == no("try_again")
  assert with("") == no("try_again")
  let reported = process.new_subject()
  let moved =
    ports.Calls(
      ..calls(),
      catalog: ports.Catalog(..catalog_support.store(), body: fn(_) {
        Ok(
          Some(string.replace(catalog_support.crm, "crm.example", "new.example")),
        )
      }),
    )
  assert question(["crm"], "tools/call", find, "tok")
    |> ext_mcp.answer(moved, process.send(reported, _), check_request, _)
    == no("try_again")
  assert process.receive(reported, 0)
    == Ok("the gateway has another address of server crm")
}

/// The gateway greets such a server before it asks, so it has the key already. It
/// is looked at all the same.
pub fn a_server_with_sessions_gets_no_key_with_the_yes_test() -> Nil {
  let free =
    ports.Catalog(..catalog_support.store(), body: fn(_) {
      Ok(Some(string.replace(catalog_support.mail, "\"ask\"", "\"allow\"")))
    })
  let send = question(["mail"], "tools/call", "{\"name\":\"send\"}", "tok")
  let with = fn(keys) {
    let reported = process.new_subject()
    let answer =
      ports.Calls(..calls(), catalog: free, keys:)
      |> ext_mcp.answer(process.send(reported, _), check_request, send)
    #(answer, process.receive(reported, 0))
  }
  assert with(catalog_support.keys("http://mail:8080/mcp"))
    == #(Ok(yes), Error(Nil))
  assert with(catalog_support.keys("http://mail:8080/old"))
    == #(no("internal"), Ok("the key of server mail is for another address"))
  let none = ports.Keys(..calls().keys, find: fn(_, _) { Ok(None) })
  assert with(none) == #(Ok(yes), Error(Nil))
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

/// The shared key of `crm` is there too.
pub fn a_person_calls_with_their_own_key_or_not_at_all_test() -> Nil {
  let asked = process.new_subject()
  let personal = catalog_support.personal(catalog_support.crm)
  let at = fn(person, routes) {
    let calls =
      ports.Calls(
        ..calls(),
        caller: fn(_) { Ok(#(person, catalog_support.everything, None)) },
        catalog: catalog_support.store_of([#("crm", personal)]),
        approve: fn(_, _, _, _, _) {
          process.send(asked, person)
          Ok(ports.Approved)
        },
      )
    ask_with(calls, call_of_crm(delete, routes))
  }
  let as_ = at(_, "crm=personal:https://crm.example/mcp")
  let key = fn(value) {
    protobuf.message([
      protobuf.text(1, "authorization"),
      protobuf.text(2, value),
    ])
    |> protobuf.bytes(1, _)
    |> protobuf.bytes(4, _)
  }
  let with = fn(value) { Ok(<<yes:bits, key(value):bits>>) }
  assert as_("ada") == with("Bearer ada")
  assert as_("bob") == with("Bearer bob")
  assert process.receive(asked, 0) == Ok("ada")
  assert process.receive(asked, 0) == Ok("bob")
  // The yes of a person is not used up for a call that cannot go out.
  assert as_("eve") == no("not_connected")
  // This gateway still sends the shared key.
  assert at("ada", routes) == no("try_again")
  assert process.receive(asked, 0) == Error(Nil)
}
