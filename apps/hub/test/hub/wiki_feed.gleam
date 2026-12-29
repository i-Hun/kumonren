//// A real stateless MCP endpoint. Its provider binds the token to the account.

import gleam/bit_array
import gleam/bytes_tree
import gleam/dynamic/decode
import gleam/erlang/process.{type Subject}
import gleam/http/request
import gleam/http/response
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{Some}
import gleam/otp/actor
import gleam/string
import hub/context.{type Context, Context, McpTools}
import hub/mcp/tools_support
import hub/wiki_mcp_support
import mcp_hub
import mist

pub type Mode {
  Permit
  Deny
  ElevenTickets
  OnlyDocument
  FirstTen
  WrongVersion
  AccessError
  ChangesError
}

type Message {
  Set(Mode)
  Get(Subject(Mode))
}

pub fn start(
  hub: tools_support.Hub,
  lead: String,
) -> #(Context, fn(Mode) -> Nil) {
  let assert Ok(mode) =
    actor.new(Permit)
    |> actor.on_message(fn(current, message) {
      case message {
        Set(next) -> actor.continue(next)
        Get(reply) -> {
          process.send(reply, current)
          actor.continue(current)
        }
      }
    })
    |> actor.start
  let port = process.new_subject()
  let assert Ok(_) =
    mist.new(fn(incoming: request.Request(mist.Connection)) {
      let assert Ok(incoming) = mist.read_body(incoming, 10_000)
      let assert Ok(body) = bit_array.to_string(incoming.body)
      let assert Ok("Bearer " <> account) =
        request.get_header(incoming, "authorization")
      let state = process.call(mode.data, 1000, Get)
      let reply = answer(body, account, lead, state)
      response.new(200)
      |> response.set_header("content-type", "application/json")
      |> response.set_body(
        mist.Bytes(bytes_tree.from_string(json.to_string(reply))),
      )
    })
    |> mist.after_start(fn(at, _, _) { process.send(port, at) })
    |> mist.port(0)
    |> mist.bind("127.0.0.1")
    |> mist.start
  let assert Ok(at) = process.receive(port, 5000)
  let url = "http://localhost:" <> int.to_string(at) <> "/mcp"
  tools_support.publish(hub, wiki_mcp_support.server(url))
  let assert Some(tools) = hub.context.mcp
  let assert Ok(vault) = mcp_hub.vault(string.repeat("s", 32))
  let keys =
    mcp_hub.keys(hub.database, vault, fn(_, form) {
      let assert Ok(person) = list.key_find(form, "code")
      Ok(
        json.to_string(
          json.object([
            #("access_token", json.string(person)),
            #("token_type", json.string("Bearer")),
          ]),
        ),
      )
    })
  #(Context(..hub.context, mcp: Some(McpTools(..tools, keys:))), fn(next) {
    process.send(mode.data, Set(next))
  })
}

fn answer(body: String, account: String, lead: String, mode: Mode) -> Json {
  let assert Ok(name) =
    json.parse(body, decode.at(["params", "name"], decode.string))
  let arg = fn(key) {
    let assert Ok(value) =
      json.parse(body, decode.at(["params", "arguments", key], decode.string))
    value
  }
  let kind = arg("kind")
  let fail =
    { name == "wiki_changes" && mode == ChangesError }
    || { name == "wiki_access" && mode == AccessError }
  let data = case name {
    "wiki_changes" -> {
      assert account == lead
      case mode == ElevenTickets {
        True -> tickets()
        False -> changes(kind, arg("cursor"))
      }
    }
    _ -> {
      assert name == "wiki_access" && account == arg("reader")
      let item = arg("item")
      assert string.starts_with(item, kind <> "-")
      let version = case mode == WrongVersion {
        True -> "unrelated"
        False -> arg("version")
      }
      let allowed = case mode {
        Deny -> False
        OnlyDocument -> kind == "document"
        FirstTen -> item != "tracker-11"
        Permit | ElevenTickets | WrongVersion | AccessError | ChangesError ->
          True
      }
      json.object([
        #("reader", json.string(account)),
        #("item", json.string(item)),
        #("version", json.string(version)),
        #("allowed", json.bool(allowed)),
      ])
    }
  }
  let result = case fail {
    True ->
      json.object([
        #("isError", json.bool(True)),
        #("message", json.string("provider-secret")),
        #("structuredContent", data),
      ])
    False ->
      json.object([#("isError", json.bool(False)), #("structuredContent", data)])
  }
  json.object([
    #("jsonrpc", json.string("2.0")),
    #("id", json.int(1)),
    #("result", result),
  ])
}

fn tickets() -> Json {
  let changes =
    list.index_map(list.repeat(Nil, 11), fn(_, index) {
      let item = "tracker-" <> int.to_string(index + 1)
      json.object([
        #("op", json.string("put")),
        #("item", json.string(item)),
        #("version", json.string("v1")),
        #("title", json.string(item)),
        #("body", json.string("Private")),
        #("url", json.string("https://example.org/" <> item)),
      ])
    })
  json.object([
    #("cursor", json.string("tickets")),
    #("changes", json.preprocessed_array(changes)),
  ])
}

fn changes(kind: String, cursor: String) -> Json {
  let next = case cursor {
    "" -> "a+=/"
    "a+=/" -> "b:2"
    "b:2" -> "c:3"
    "c:3" -> "gone"
    _ -> panic as "unexpected cursor"
  }
  let item = #("item", json.string(kind <> "-1"))
  let change = case next {
    "gone" -> json.object([#("op", json.string("remove")), item])
    _ ->
      json.object([
        #("op", json.string("put")),
        item,
        #("version", json.string(next)),
        #("title", json.string("Private " <> kind)),
        #("body", json.string(kind <> " revision " <> next)),
        #("url", json.string("https://example.org/" <> kind)),
      ])
  }
  json.object([
    #("cursor", json.string(next)),
    #("changes", json.preprocessed_array([change])),
  ])
}
