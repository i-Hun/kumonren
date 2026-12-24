//// One tool as a server describes it, and the text that offers it to people.
//// What a server says about its own tools is a hint: a person reads the text
//// before it is published. Pure.

import gleam/dynamic.{type Dynamic}
import gleam/dynamic/decode.{type Decoder}
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None}
import gleam/result
import gleam/string
import mcp_calls/output_schema

pub type Offer {
  Offer(
    name: String,
    description: String,
    input_schema: Json,
    /// Only one that `output_schema` obeys.
    output_schema: Option(Json),
    /// The server says that it changes nothing.
    only_reads: Bool,
  )
}

pub fn decoder() -> Decoder(Offer) {
  use name <- decode.field("name", decode.string)
  use title <- decode.optional_field("title", None, text())
  use description <- decode.optional_field("description", None, text())
  use input_schema <- decode.field("inputSchema", any())
  use output_schema <- decode.optional_field(
    "outputSchema",
    None,
    decode.map(decode.dynamic, obeyed),
  )
  use only_reads <- decode.optional_field("annotations", False, only_reads())
  let description =
    [description, title]
    |> option.values
    |> list.find(fn(text) { string.trim(text) != "" })
    |> result.unwrap(name)
  decode.success(Offer(
    name:,
    description:,
    input_schema:,
    output_schema:,
    only_reads:,
  ))
}

fn text() -> Decoder(Option(String)) {
  decode.optional(decode.string)
}

fn only_reads() -> Decoder(Bool) {
  decode.optional_field("readOnlyHint", False, decode.bool, decode.success)
}

/// The schema itself, when nothing in it would only look like a guard.
fn obeyed(schema: Dynamic) -> Option(Json) {
  decode.run(schema, output_schema.decoder())
  |> result.try(fn(_) { decode.run(schema, any()) })
  |> option.from_result
}

fn any() -> Decoder(Json) {
  decode.map(output_schema.value(), output_schema.to_json)
}

/// The text of a server, one tool on a line. A tool asks a person unless the
/// server says that it only reads.
pub fn write(url: String, protocol: String, offers: List(Offer)) -> String {
  let head =
    json.object([
      #("url", json.string(url)),
      #("protocol", json.string(protocol)),
      #("description", json.string("Tools of " <> url)),
    ])
    |> json.to_string
    |> string.drop_end(1)
  let tools =
    list.map(offers, fn(offer) { json.to_string(tool(offer)) })
    |> string.join(",\n")
  head <> ",\"tools\":[\n" <> tools <> "\n]}"
}

fn tool(offer: Offer) -> Json {
  let mode = case offer.only_reads {
    True -> "allow"
    False -> "ask"
  }
  let every_text = json.object([#("type", json.string("string"))])
  json.object([
    #("name", json.string(offer.name)),
    #("mode", json.string(mode)),
    #("description", json.string(offer.description)),
    #("input_schema", offer.input_schema),
    #("output_schema", option.unwrap(offer.output_schema, every_text)),
  ])
}
