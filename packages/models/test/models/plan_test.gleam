//// A model paid by the plan of a person: what it is sent, and how
//// its answer is read when nobody watches the text.

import gleam/bit_array
import gleam/bytes_tree
import gleam/dict
import gleam/erlang/process.{type Subject}
import gleam/http/response
import gleam/option.{None}
import gleam/string
import mist
import models
import models/input as model_input
import models/ports

const input =
  "{\"messages\":[{\"role\":\"system\",\"content\":\"Be brief.\"},{\"role\":\"user\",\"content\":\"hi\"},{\"role\":\"system\",\"content\":\"Status: fine.\"}],\"tools\":[]}"

const events =
  "data: {\"model\":\"planned\",\"choices\":[{\"delta\":{\"content\":\"yes\"},\"finish_reason\":\"stop\"}]}\n\ndata: {\"choices\":[],\"usage\":{\"prompt_tokens\":5,\"completion_tokens\":7}}\n\ndata: [DONE]\n\n"

fn serve(seen: Subject(String)) -> Int {
  let port = process.new_subject()
  let assert Ok(_) =
    mist.new(fn(received) {
      let assert Ok(read) = mist.read_body(received, 100_000)
      let assert Ok(text) = bit_array.to_string(read.body)
      process.send(seen, text)
      let plain =
        "{\"model\":\"planned\",\"choices\":[{\"message\":{\"content\":\"yes\"}}],\"usage\":{\"prompt_tokens\":5,\"completion_tokens\":7}}"
      let #(kind, body) = case string.contains(text, "\"stream\":true") {
        True -> #("text/event-stream", events)
        False -> #("application/json", plain)
      }
      response.new(200)
      |> response.set_header("content-type", kind)
      |> response.set_body(mist.Bytes(bytes_tree.from_string(body)))
    })
    |> mist.port(0)
    |> mist.bind("127.0.0.1")
    |> mist.after_start(fn(number, _, _) { process.send(port, number) })
    |> mist.start
  let assert Ok(number) = process.receive(port, within: 5000)
  number
}

fn ask(plan: List(String)) -> String {
  let seen = process.new_subject()
  let url = "http://127.0.0.1:" <> string.inspect(serve(seen)) <> "/v1"
  let assert Ok(provider) =
    models.openai_provider(
      url:,
      key: "secret-key",
      timeout_ms: 5000,
      effort: "",
      plan:,
    )
  let assert Ok(input) = model_input.parse(input)
  let assert Ok(answer) =
    provider.send(ports.Request(
      request_id: "r-1",
      route: "planned",
      input:,
      images: dict.new(),
      max_output_tokens: 100,
      show: None,
      cache_hints: True,
    ))
  assert string.contains(answer.output, "\"content\":\"yes\"")
  assert #(answer.input_tokens, answer.output_tokens) == #(5, 7)
  let assert Ok(sent) = process.receive(seen, within: 0)
  sent
}

pub fn a_planned_model_is_asked_for_a_stream_with_instructions_test() -> Nil {
  let sent = ask(["other", "planned"])
  assert string.contains(
    sent,
    "\"instructions\":\"Be brief.\\n\\nStatus: fine.\"",
  )
  assert string.contains(
    sent,
    "\"messages\":[{\"role\":\"user\",\"content\":\"hi\"}]",
  )
  assert !string.contains(sent, "\"role\":\"system\"")
  assert !string.contains(sent, "developer")
  assert string.contains(sent, "\"stream\":true")
  assert string.contains(sent, "\"include_usage\":true")
  assert !string.contains(sent, "cache_control")
}

pub fn another_model_is_asked_as_before_test() -> Nil {
  let sent = ask(["other"])
  assert string.contains(sent, "\"role\":\"system\",\"content\":\"Be brief.\"")
  assert string.contains(sent, "Status: fine.")
  assert !string.contains(sent, "\"instructions\"")
  assert !string.contains(sent, "\"stream\"")
}
