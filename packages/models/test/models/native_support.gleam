//// A server on this computer that answers with events, and one tool turn to
//// ask it with.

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
import model_providers
import models/domain
import models/input
import models/ports

pub type Seen {
  Seen(path: String, headers: List(#(String, String)), body: String)
}

pub type Answer {
  Answer(status: Int, headers: List(#(String, String)), body: String)
}

/// The data of these events, each behind its name.
pub fn events(data: List(String)) -> Answer {
  let body =
    list.map(data, fn(data) { "event: some\ndata: " <> data <> "\n\n" })
    |> string.concat
  Answer(200, [#("content-type", "text/event-stream; charset=utf-8")], body)
}

/// Gives the address up to the version.
pub fn serve(seen: Subject(Seen), answer: fn(String) -> Answer) -> String {
  let port = process.new_subject()
  let handler = fn(received: Request(mist.Connection)) {
    let assert Ok(read) = mist.read_body(received, 1_000_000)
    let assert Ok(body) = bit_array.to_string(read.body)
    process.send(seen, Seen(read.path, read.headers, body))
    let answer = answer(body)
    response.new(answer.status)
    |> response.set_body(mist.Bytes(bytes_tree.from_string(answer.body)))
    |> list.fold(answer.headers, _, fn(response, header) {
      response.set_header(response, header.0, header.1)
    })
  }
  let assert Ok(_) =
    mist.new(handler)
    |> mist.port(0)
    |> mist.bind("127.0.0.1")
    |> mist.after_start(fn(number, _, _) { process.send(port, number) })
    |> mist.start
  let assert Ok(number) = process.receive(port, within: 5000)
  "http://127.0.0.1:" <> int.to_string(number) <> "/v1"
}

pub fn provider(
  format: String,
  url: String,
  key: String,
  effort: String,
) -> ports.Provider {
  let assert Some(format) = model_providers.named_format(format, url)
  let assert Ok(provider) =
    model_providers.at(url:, format:, key:, timeout_ms: 5000, effort:, plan: [])
  provider
}

pub fn request(
  messages: String,
  route: String,
  show: Option(Subject(String)),
) -> ports.Request {
  let text = "{\"messages\":[" <> messages <> "],\"tools\":[" <> tool <> "]}"
  let assert Ok(input) = input.parse(text)
  ports.Request(
    request_id: "t/model-1",
    route:,
    input:,
    images: dict.from_list([
      #("abc", ports.Image("image/png", <<1, 2, 3>>)),
    ]),
    max_output_tokens: 100,
    cache_hints: True,
    show: option.map(show, fn(shown) {
      fn(text) {
        process.send(shown, text)
        Ok(Nil)
      }
    }),
  )
}

const tool =
  "{\"type\":\"function\",\"function\":{\"name\":\"weather.get\",\"description\":\"The weather\",\"parameters\":{\"type\":\"object\"}}}"

pub const system = "{\"role\":\"system\",\"content\":\"You help.\"}"

pub const question = "{\"role\":\"user\",\"content\":\"Paris?\"}"

pub fn user(text: String) -> String {
  json.object([#("role", json.string("user")), #("content", json.string(text))])
  |> json.to_string
}

pub fn result(id: String, text: String) -> String {
  json.object([
    #("role", json.string("tool")),
    #("tool_call_id", json.string(id)),
    #("content", json.string(text)),
  ])
  |> json.to_string
}

pub type Said {
  Said(
    content: String,
    reasoning: String,
    calls: List(#(String, String, String)),
    cut: Bool,
    declined: Bool,
  )
}

pub fn said(answer: domain.Answer) -> Said {
  let call = {
    use id <- decode.field("id", decode.string)
    use name <- decode.field("name", decode.string)
    use arguments <- decode.field("arguments", decode.string)
    decode.success(#(id, name, arguments))
  }
  let assert Ok(said) =
    json.parse(answer.output, {
      use content <- decode.field("content", decode.string)
      use reasoning <- decode.field("reasoning", decode.string)
      use calls <- decode.field("tool_calls", decode.list(call))
      use cut <- decode.field("cut", decode.bool)
      use declined <- decode.optional_field("declined", False, decode.bool)
      decode.success(Said(content:, reasoning:, calls:, cut:, declined:))
    })
  said
}

/// The reply as the next request has it.
pub fn replied(said: Said) -> String {
  let calls =
    json.array(said.calls, fn(call) {
      json.object([
        #("id", json.string(call.0)),
        #("type", json.string("function")),
        #(
          "function",
          json.object([
            #("name", json.string(call.1)),
            #("arguments", json.string(call.2)),
          ]),
        ),
      ])
    })
  json.object([
    #("role", json.string("assistant")),
    #("content", json.string(said.content)),
    #("reasoning_content", json.string(said.reasoning)),
    #("tool_calls", calls),
  ])
  |> json.to_string
}

pub fn joined(messages: List(String)) -> String {
  string.join(messages, ",")
}

pub fn body(seen: Subject(Seen)) -> String {
  let assert Ok(seen) = process.receive(seen, within: 1000)
  seen.body
}

pub fn shown(texts: Subject(String)) -> String {
  case process.receive(texts, within: 0) {
    Ok(text) -> text <> shown(texts)
    Error(Nil) -> ""
  }
}

pub fn failure(
  answer: Result(domain.Answer, ports.Interrupted),
) -> Option(domain.Failure) {
  case answer {
    Ok(_) -> None
    Error(ports.Interrupted(failure:)) -> Some(failure)
  }
}
