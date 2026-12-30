//// Translate OTP's XML events without resolving DTDs or declared entities.

import gleam/bool
import gleam/dynamic.{type Dynamic}
import gleam/dynamic/decode
import gleam/erlang/atom
import gleam/erlang/charlist.{type Charlist}
import gleam/result
import gleam/string

pub type Failure {
  InvalidXml
}

/// Fold over the start, text and end events of an XML document.
pub fn fold(
  input: String,
  initial: state,
  start: fn(state, String) -> state,
  text: fn(state, String) -> state,
  end: fn(state) -> state,
) -> Result(state, Failure) {
  let events = fn(event, _location, state) {
    let tag = event_tag(event)
    case tag {
      "startElement" -> start(state, event_text(event, 3))
      "characters" | "ignorableWhitespace" -> text(state, event_text(event, 2))
      "endElement" -> end(state)
      _ -> state
    }
  }
  let reply =
    stream(input, [
      erase(#(atom.create("event_fun"), events)),
      erase(#(atom.create("event_state"), initial)),
      atom.to_dynamic(atom.create("disallow_entities")),
      erase(#(atom.create("external_entities"), atom.create("none"))),
    ])
  use <- bool.guard(event_tag(reply) != "ok", Error(InvalidXml))
  use rest <- result.try(
    decode.run(reply, decode.at([2], decode.string))
    |> result.replace_error(InvalidXml),
  )
  use <- bool.guard(string.trim(rest) != "", Error(InvalidXml))
  // On success this is the state returned by the last event callback.
  Ok(event_state(2, reply))
}

fn event_tag(value: Dynamic) -> String {
  case decode.run(value, decode.at([0], atom.decoder())) {
    Ok(tag) -> atom.to_string(tag)
    Error(_) -> ""
  }
}

fn event_text(event: Dynamic, index: Int) -> String {
  event_charlist(index, event) |> charlist.to_string
}

@external(erlang, "gleam_erlang_ffi", "identity")
fn erase(value: value) -> Dynamic

@external(erlang, "xmerl_sax_parser", "stream")
fn stream(input: String, options: List(Dynamic)) -> Dynamic

@external(erlang, "erlang", "element")
fn event_charlist(index: Int, event: Dynamic) -> Charlist

@external(erlang, "erlang", "element")
fn event_state(index: Int, reply: Dynamic) -> state
