//// The gateway gets the key of a stateless server at its decision. It has to be
//// the one that the hub prepared the call with.

import gleam/bit_array
import gleam/erlang/process
import gleam/json
import gleam/option.{type Option, None, Some}
import mcp_hub
import mcp_hub/catalog_support
import mcp_hub/decide_call/ext_mcp
import mcp_hub/ports
import mcp_hub/sign_in
import mcp_hub/vault.{type Sealed}
import protobuf

const url = "https://crm.example/mcp"

fn personal_key(access: String, refresh: Option(String)) -> Sealed {
  let assert Ok(sealed) =
    catalog_support.grant(access, refresh)
    |> sign_in.grant_to_text
    |> vault.seal(
      catalog_support.vault(),
      "crm",
      vault.Person("ada"),
      vault.personal_header,
      url,
      _,
    )
  sealed
}

fn keys(key: Sealed, version: BitArray) -> ports.Keys {
  ports.Keys(
    ..catalog_support.keys(url),
    find_grant: fn(_, _) { Ok(Some(#(key, version))) },
    age: fn(_) { Ok(ports.Fresh) },
  )
}

fn catalog() -> mcp_hub.Catalog {
  catalog_support.store_of([
    #("crm", catalog_support.personal(catalog_support.crm)),
  ])
}

fn prepared(keys: ports.Keys) -> mcp_hub.CallKey {
  let assert Ok(tool) =
    mcp_hub.describe_tool(
      catalog(),
      catalog_support.everything,
      "crm/find_customer",
    )
  let assert Ok(call) = mcp_hub.key_for_call(keys, tool, person: "ada")
  call
}

/// The parameters of the request, with this in `_meta`.
fn params(meta: List(#(String, json.Json))) -> String {
  json.object([
    #("name", json.string("find_customer")),
    #("arguments", json.object([])),
    #("_meta", json.object(meta)),
  ])
  |> json.to_string
}

fn version_of(call: mcp_hub.CallKey) -> List(#(String, json.Json)) {
  case call.meta {
    Some(#(field, value)) -> [#(field, json.string(value))]
    None -> []
  }
}

/// What the gateway is told, and whether anybody was asked for a yes.
fn decide(
  catalog: mcp_hub.Catalog,
  keys: ports.Keys,
  params: String,
) -> #(BitArray, Bool) {
  let approved = process.new_subject()
  let calls =
    ports.Calls(
      caller: fn(_) { Ok(#("ada", catalog_support.everything, None)) },
      catalog:,
      keys:,
      approve: fn(_, _, _, _, _) {
        process.send(approved, Nil)
        Ok(ports.Approved)
      },
    )
  let metadata = fn(name, value) {
    protobuf.bytes(
      1,
      protobuf.message([
        protobuf.text(1, name),
        protobuf.bytes(2, protobuf.text(3, value)),
      ]),
    )
  }
  let routes = "crm=personal:" <> url
  let question =
    protobuf.message([
      protobuf.text(1, "crm"),
      protobuf.text(2, "tools/call"),
      protobuf.bytes(
        3,
        protobuf.message([
          metadata("token", "tok"),
          metadata("routes", routes),
        ]),
      ),
      protobuf.text(4, params),
    ])
  let assert Ok(answer) =
    ext_mcp.answer(
      calls,
      fn(_) { Nil },
      "/agentgateway.dev.ext_mcp.ExtMcp/CheckRequest",
      question,
    )
  #(answer, process.receive(approved, 0) == Ok(Nil))
}

fn refused(code: String) -> BitArray {
  protobuf.bytes(
    3,
    protobuf.message([
      protobuf.number(1, 1),
      protobuf.text(2, "kumonren refused: " <> code),
    ]),
  )
}

/// The yes with the key `access` in the header `authorization`.
fn passed(access: String) -> BitArray {
  protobuf.message([
    protobuf.bytes(1, <<>>),
    protobuf.bytes(
      4,
      protobuf.bytes(
        1,
        protobuf.message([
          protobuf.text(1, "authorization"),
          protobuf.bytes(2, bit_array.from_string("Bearer " <> access)),
        ]),
      ),
    ),
  ])
}

pub fn an_unversioned_call_can_only_use_a_non_refreshable_key_test() -> Nil {
  let original = keys(personal_key("at-1", None), <<1>>)
  let call = prepared(original)
  assert call.meta == None
  let request = params(version_of(call))
  assert decide(catalog(), original, request) == #(passed("at-1"), True)
  let replacement = keys(personal_key("at-2", None), <<2>>)
  assert decide(catalog(), replacement, request) == #(passed("at-2"), True)
  let refreshable = keys(personal_key("at-3", Some("rt-3")), <<3>>)
  assert decide(catalog(), refreshable, request)
    == #(refused("key_changed"), False)
}

pub fn a_key_replaced_before_the_decision_is_not_sent_test() -> Nil {
  let call = prepared(keys(personal_key("at-1", Some("rt-1")), <<1>>))
  assert call.header == None
  let request = params(version_of(call))
  let replacement = keys(personal_key("at-2", Some("rt-2")), <<2>>)
  assert decide(catalog(), replacement, request)
    == #(refused("key_changed"), False)
  let non_refreshable = keys(personal_key("at-3", None), <<3>>)
  assert decide(catalog(), non_refreshable, request)
    == #(refused("key_changed"), False)
}

pub fn the_prepared_key_goes_out_and_can_be_made_old_test() -> Nil {
  let expired = process.new_subject()
  let key = personal_key("at-1", Some("rt-1"))
  let keys =
    ports.Keys(..keys(key, <<1>>), expire: fn(server, person, version) {
      process.send(expired, #(server, person, version))
      Ok(Nil)
    })
  let call = prepared(keys)
  assert decide(catalog(), keys, params(version_of(call)))
    == #(passed("at-1"), True)
  assert call.refused() == Ok(Nil)
  assert process.receive(expired, 0) == Ok(#("crm", "ada", <<1>>))
}

/// Each request has its own, so that a server cannot follow a key.
pub fn a_version_is_new_for_each_request_test() -> Nil {
  let keys = keys(personal_key("at-1", Some("rt-1")), <<1>>)
  assert prepared(keys).meta != prepared(keys).meta
}

pub fn a_refreshable_key_requires_a_valid_binding_before_approval_test() -> Nil {
  let keys = keys(personal_key("at-1", Some("rt-1")), <<1>>)
  assert decide(catalog(), keys, params([])) == #(refused("key_changed"), False)
  let assert Some(#(field, _)) = prepared(keys).meta
  let broken = fn(value) { decide(catalog(), keys, params([#(field, value)])) }
  let no = #(refused("invalid_call"), False)
  assert broken(json.string("")) == no
  assert broken(json.string("abc")) == no
  assert broken(json.string("a!.b!")) == no
  assert broken(json.int(1)) == no
  assert broken(json.null()) == no
}

pub fn a_shared_key_needs_no_version_test() -> Nil {
  let keys = catalog_support.keys(url)
  let store = catalog_support.store_of([#("crm", catalog_support.crm)])
  let assert Ok(tool) =
    mcp_hub.describe_tool(
      store,
      catalog_support.everything,
      "crm/find_customer",
    )
  let assert Ok(call) = mcp_hub.key_for_call(keys, tool, person: "ada")
  assert call.meta == None
}
