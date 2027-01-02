//// A server with the format of OpenAI and what an administrator sends about it.

import exception
import gleam/bit_array
import gleam/bytes_tree
import gleam/dict
import gleam/dynamic/decode
import gleam/erlang/process.{type Subject}
import gleam/http
import gleam/http/request.{type Request}
import gleam/http/response
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import hub/api_session_support.{type Browser}
import hub/config
import hub/context.{type Context, Context}
import hub/setup/service
import hub/support
import mcp_hub
import mist
import model_providers
import pog
import sessions
import wisp
import wisp/simulate

/// What the server got: who asked and the body.
pub type Asked {
  Asked(authorization: String, body: String)
}

/// Answers as the model that is asked and calls the tool of a test, or refuses
/// every key but `sk-good`.
pub fn serve(asked: Subject(Asked)) -> String {
  let port = process.new_subject()
  let assert Ok(_) =
    mist.new(fn(received: Request(mist.Connection)) {
      let assert Ok(read) = mist.read_body(received, 1_000_000)
      let assert Ok(body) = bit_array.to_string(read.body)
      let assert Ok(authorization) = request.get_header(read, "authorization")
      process.send(asked, Asked(authorization:, body:))
      let assert Ok(model) =
        json.parse(body, decode.at(["model"], decode.string))
      let #(status, answer) = case authorization {
        "Bearer sk-good" | "Bearer provider-key" -> #(
          200,
          "{\"model\":\""
            <> model
            <> "\",\"choices\":[{\"message\":{\"role\":\"assistant\",\"content\":\"From the web\""
            <> case string.contains(body, "\"name\":\"ready\"") {
            True ->
              ",\"tool_calls\":[{\"id\":\"1\",\"type\":\"function\",\"function\":{\"name\":\"ready\",\"arguments\":\"{}\"}}]"
            False -> ""
          }
            <> "}}],\"usage\":{\"prompt_tokens\":100,\"completion_tokens\":10}}",
        )
        _ -> #(401, "{\"error\":{\"message\":\"no\"}}")
      }
      response.new(status)
      |> response.set_body(mist.Bytes(bytes_tree.from_string(answer)))
    })
    |> mist.port(0)
    |> mist.bind("127.0.0.1")
    |> mist.after_start(fn(number, _, _) { process.send(port, number) })
    |> mist.start
  let assert Ok(number) = process.receive(port, within: 5000)
  "http://127.0.0.1:" <> int.to_string(number) <> "/v1"
}

/// The hub with a vault, and with the model gateway at this address.
pub fn hub(
  context: Context,
  secret: String,
  gateway: Option(String),
) -> Context {
  let settings = dict.from_list(support.settings())
  let settings = case gateway {
    Some(url) -> dict.insert(settings, "KUMONREN_MODEL_GATEWAY_URL", url)
    None -> settings
  }
  let assert Ok(vault) = mcp_hub.vault(secret)
  Context(
    ..context,
    review_vault: Some(vault),
    installation: service.Dependencies(
      ..context.installation,
      setting: support.reader(settings),
    ),
  )
}

/// A fresh hub with the setup placeholder, reading providers from PostgreSQL.
pub fn first_chat(
  original: Context,
  secret: String,
  extra: List(#(String, String)),
  expected: Option(String),
) -> Nil {
  let values =
    list.key_set(support.settings(), "KUMONREN_MODEL", "connect-a-model")
  let get = support.reader(dict.from_list(list.append(values, extra)))
  let assert Ok(settings) = config.read(get)
  let ctx = context.build(original.database, settings, original.provider)
  let ctx = hub(ctx, secret, None)
  let user = api_session_support.sign_in(ctx)
  let request =
    api_session_support.ask(user, http.Get, "/api/v1/model-purposes")
  let assert #(200, preview) = support.send(ctx, request)
  let effective = {
    use kind <- decode.field("purpose", decode.string)
    use model <- decode.field("effective_model", decode.optional(decode.string))
    decode.success(#(kind, model))
  }
  let assert Ok(choices) =
    json.parse(preview, decode.at(["purposes"], decode.list(effective)))
  assert list.key_find(choices, "chat") == Ok(expected)
  let name = support.fresh("chat")
  case expected {
    None -> {
      assert support.message(ctx, name, name)
        == #(409, "{\"error\":\"model_not_selected\"}")
      assert sessions.session_model(ctx.database, name) == Ok(None)
    }
    Some(model) -> {
      let #(_, claim) = support.open_and_claim(ctx, name)
      assert support.text_of(claim, "model") == model
      let id = support.text_of(claim, "turn_id")
      let assert Ok(_) = sessions.fail_turn(ctx.turns, id, 1, "drained")
      Nil
    }
  }
}

/// The providers of a test are gone after it, also when an assertion fails.
pub fn cleaned(database: pog.Connection, name: String, run: fn() -> a) -> a {
  use <- exception.defer(fn() {
    let assert Ok(_) = model_providers.remove(database, name)
  })
  run()
}

pub const model = [
  #("context_tokens", 100_000),
  #("max_output_tokens", 1000),
  #("input_price", 3_000_000),
  #("output_price", 4_000_000),
]

pub fn model_json(name: String, numbers: List(#(String, Int))) -> Json {
  let numbers = list.map(numbers, fn(one) { #(one.0, json.int(one.1)) })
  json.object([#("name", json.string(name)), ..numbers])
}

/// A server with a key. `more` stands over it.
pub fn openai(address: String, more: List(#(String, Json))) -> Json {
  [
    #("kind", json.string("openai")),
    #("address", json.string(address)),
    #("role", json.null()),
    #("key", json.string("sk-good")),
    #("models", json.preprocessed_array([model_json("m-web", model)])),
    #("revision", json.null()),
  ]
  |> dict.from_list
  |> dict.merge(dict.from_list(more))
  |> dict.to_list
  |> json.object
}

pub fn change(
  admin: Browser,
  method: http.Method,
  path: String,
  body: Json,
) -> wisp.Request {
  api_session_support.ask(admin, method, path)
  |> api_session_support.with_key(admin.form_key)
  |> simulate.json_body(body)
}
