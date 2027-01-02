//// What reaches the server, over real HTTP on this computer.

import gleam/bit_array
import gleam/bytes_tree
import gleam/dict
import gleam/dynamic/decode
import gleam/erlang/process.{type Subject}
import gleam/http/request.{type Request}
import gleam/http/response
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import mist
import model_probe
import model_providers.{Gateway}
import models/input
import models/native_support
import models/ports
import models/providers/domain.{
  type Settings, Anthropic, Bedrock, CloudRole, Gemini, Key, OpenAi, Settings,
  Vertex,
}

type Seen {
  Seen(authorization: String, body: String)
}

/// Answers as the model that the request names, or as `model`.
fn serve(seen: Subject(Seen), model: Option(String)) -> String {
  let port = process.new_subject()
  let assert Ok(_) =
    mist.new(fn(received: Request(mist.Connection)) {
      let assert Ok(read) = mist.read_body(received, 100_000)
      let assert Ok(text) = bit_array.to_string(read.body)
      let assert Ok(key) = request.get_header(read, "authorization")
      process.send(seen, Seen(key, text))
      let assert Ok(asked) =
        json.parse(text, decode.at(["model"], decode.string))
      let answer =
        "{\"model\":\""
        <> option.unwrap(model, asked)
        <> "\",\"choices\":[{\"message\":{\"role\":\"assistant\",\"content\":\"OK\"}}],\"usage\":{\"prompt_tokens\":5,\"completion_tokens\":7}}"
      response.new(200)
      |> response.set_body(mist.Bytes(bytes_tree.from_string(answer)))
    })
    |> mist.port(0)
    |> mist.bind("127.0.0.1")
    |> mist.after_start(fn(number, _, _) { process.send(port, number) })
    |> mist.start
  let assert Ok(number) = process.receive(port, within: 5000)
  "http://127.0.0.1:" <> int.to_string(number) <> "/v1"
}

fn provider(
  settings: Settings,
  key: String,
  gateway: Option(model_providers.Gateway),
) -> Result(ports.Provider, model_providers.NoWay) {
  model_providers.provider(
    name: "work",
    settings:,
    key:,
    gateway:,
    timeout_ms: 5000,
    effort: "",
  )
}

fn ask(provider: ports.Provider, route: String) -> String {
  let assert Ok(input) =
    input.parse(
      "{\"messages\":[{\"role\":\"user\",\"content\":\"hi\"}],\"tools\":[]}",
    )
  let assert Ok(answer) =
    provider.send(ports.Request(
      request_id: "r",
      route:,
      input:,
      images: dict.new(),
      max_output_tokens: 10,
      cache_hints: False,
      show: None,
    ))
  answer.model
}

fn field(body: String, name: String) -> Result(String, json.DecodeError) {
  json.parse(body, decode.at([name], decode.string))
}

pub fn the_gateway_gets_the_key_of_the_provider_and_its_own_test() -> Nil {
  let seen = process.new_subject()
  let gateway = Some(Gateway(serve(seen, None), "hub-key"))
  let gemini = Settings(Gemini, "", "", "", Key)
  let assert Ok(provider) = provider(gemini, "secret", gateway)
  // People know the model by the name of the provider and its own.
  assert ask(provider, "work/gemini-x") == "work/gemini-x"
  let assert Ok(Seen(authorization:, body:)) = process.receive(seen, 1000)
  assert authorization == "Bearer hub-key"
  assert field(body, "model") == Ok("kumonren/gemini/gemini-x")
  assert field(body, "api_key") == Ok("secret")
}

pub fn a_cloud_role_signs_in_without_a_key_test() -> Nil {
  let seen = process.new_subject()
  let gateway = Some(Gateway(serve(seen, None), "hub-key"))
  let role = "arn:aws:iam::1:role/models"
  let bedrock = Settings(Bedrock, "", "eu-west-1", "", CloudRole(role))
  let assert Ok(server) = provider(bedrock, "", gateway)
  assert ask(server, "work/anthropic.claude-x") == "work/anthropic.claude-x"
  let assert Ok(Seen(body:, ..)) = process.receive(seen, 1000)
  assert field(body, "model") == Ok("kumonren/bedrock/anthropic.claude-x")
  assert field(body, "aws_role_name") == Ok(role)
  assert field(body, "aws_region_name") == Ok("eu-west-1")
  assert !string.contains(body, "api_key")

  let vertex = Settings(Vertex, "", "europe-west1", "p", CloudRole(""))
  let assert Ok(server) = provider(vertex, "", gateway)
  assert ask(server, "work/gemini-x") == "work/gemini-x"
  let assert Ok(Seen(body:, ..)) = process.receive(seen, 1000)
  assert field(body, "vertex_project") == Ok("p")
  assert field(body, "vertex_location") == Ok("europe-west1")
  assert !string.contains(body, "aws_")
}

/// An installation without the gateway still has servers with the format of
/// OpenAI, and nothing else.
pub fn without_a_gateway_the_hub_asks_an_openai_server_itself_test() -> Nil {
  let seen = process.new_subject()
  let openai = Settings(OpenAi, serve(seen, None), "", "", Key)
  let assert Ok(server) = provider(openai, "secret", None)
  assert ask(server, "work/local-x") == "work/local-x"
  let assert Ok(Seen(authorization:, body:)) = process.receive(seen, 1000)
  assert authorization == "Bearer secret"
  assert field(body, "model") == Ok("local-x")
  assert !string.contains(body, "secret")

  let gemini = Settings(Gemini, "", "", "", Key)
  let assert Error(model_providers.NoGateway) = provider(gemini, "k", None)
  let assert Error(model_providers.Unusable("key")) = provider(openai, "", None)
  let assert Error(model_providers.Unusable("key")) =
    provider(gemini, "a\nb", Some(Gateway("http://x/v1", "k")))
  Nil
}

/// With a gateway and without one.
pub fn the_hub_asks_anthropic_itself_test() -> Nil {
  let seen = process.new_subject()
  let stream =
    native_support.events([
      "{\"type\":\"message_start\",\"message\":{\"model\":\"claude-x\",\"usage\":{\"input_tokens\":5,\"output_tokens\":1}}}",
      "{\"type\":\"message_delta\",\"delta\":{\"stop_reason\":\"end_turn\"},\"usage\":{\"output_tokens\":7}}",
      "{\"type\":\"message_stop\"}",
    ])
  let address = native_support.serve(seen, fn(_) { stream })
  let anthropic = Settings(Anthropic, address, "", "", Key)
  use gateway <- list.each([None, Some(Gateway("http://127.0.0.1:1/v1", "k"))])
  let assert Ok(server) = provider(anthropic, "secret", gateway)
  assert ask(server, "work/claude-x") == "work/claude-x"
  let assert Ok(native_support.Seen(path:, headers:, body:)) =
    process.receive(seen, 1000)
  assert path == "/v1/messages"
  assert list.key_find(headers, "x-api-key") == Ok("secret")
  assert field(body, "model") == Ok("claude-x")
  assert !string.contains(body, "secret")
}

/// Nothing is sent, the addresses are real.
pub fn known_addresses_need_no_gateway_test() -> Nil {
  let openai = Settings(OpenAi, "https://api.openai.com/v1", "", "", Key)
  let anthropic = Settings(Anthropic, "", "", "", Key)
  let assert Ok(_) = provider(openai, "secret", None)
  let assert Ok(_) = provider(anthropic, "secret", None)
  Nil
}

/// A turn would refuse such an answer after paying for it, so the test in the
/// web has to say it first.
pub fn an_answer_of_another_model_keeps_its_name_test() -> Nil {
  let seen = process.new_subject()
  let address = serve(seen, Some("local-x-2026-12-01"))
  let openai = Settings(OpenAi, address, "", "", Key)
  let assert Ok(server) = provider(openai, "secret", None)
  assert ask(server, "work/local-x") == "local-x-2026-12-01"
  assert model_probe.ask(server, "work/local-x", max_output_tokens: 10)
    == Error(model_probe.BadAnswer("the answer names another model"))
}
