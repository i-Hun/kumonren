//// One tool as a server describes it, and the text that offers it to people.
//// What a server says about its own tools is a hint: a person reads the text
//// before it is published. Pure.

import gleam/dynamic.{type Dynamic}
import gleam/dynamic/decode.{type Decoder}
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import mcp_calls/output_schema

pub type Offer {
  Offer(
    name: String,
    description: String,
    input_schema: Json,
    output_schema: Output,
    mode: Mode,
  )
}

/// How much the server says that a tool can do.
pub type Mode {
  Reads
  Changes
  /// It cannot be taken back.
  Destroys
}

/// What the tool says of its answers.
pub type Output {
  /// `output_schema` obeys all of it.
  Obeyed(Json)
  /// It has a keyword that nobody would check.
  NotObeyed
  Silent
}

/// Whether the server wants an argument of a call repeated in a header
/// (`x-mcp-header` of MCP 2026-07-28).
pub fn wants_headers(offer: Offer) -> Bool {
  json.to_string(offer.input_schema) |> string.contains("\"x-mcp-header\":")
}

pub fn decoder() -> Decoder(Offer) {
  use name <- decode.field("name", decode.string)
  use title <- decode.optional_field("title", None, text())
  use description <- decode.optional_field("description", None, text())
  use input_schema <- decode.field("inputSchema", any())
  use output_schema <- decode.optional_field(
    "outputSchema",
    Silent,
    decode.map(decode.optional(decode.dynamic), output),
  )
  use mode <- decode.optional_field(
    "annotations",
    Changes,
    decode.map(decode.optional(mode()), option.unwrap(_, Changes)),
  )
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
    mode:,
  ))
}

fn text() -> Decoder(Option(String)) {
  decode.optional(decode.string)
}

/// Hints of the server. MCP takes a tool without any for a destroying one, which
/// would make one of every tool of most servers.
fn mode() -> Decoder(Mode) {
  let hint = decode.map(decode.optional(decode.bool), option.unwrap(_, False))
  use reads <- decode.optional_field("readOnlyHint", False, hint)
  use destroys <- decode.optional_field("destructiveHint", False, hint)
  decode.success(case destroys, reads {
    True, _ -> Destroys
    False, True -> Reads
    False, False -> Changes
  })
}

fn output(schema: Option(Dynamic)) -> Output {
  let obeyed = fn(schema) {
    decode.run(schema, output_schema.decoder())
    |> result.try(fn(_) { decode.run(schema, any()) })
  }
  case option.map(schema, obeyed) {
    None -> Silent
    Some(Ok(schema)) -> Obeyed(schema)
    Some(Error(_)) -> NotObeyed
  }
}

fn any() -> Decoder(Json) {
  decode.map(output_schema.value(), output_schema.to_json)
}

/// The text of a server, one tool on a line. A tool asks a person unless the
/// server says that it only reads, and alone when it says that it destroys. A
/// `remark` is for whoever reads the text. Without `sign_in` they also decide
/// whether each person signs in instead of the shared key.
pub fn write(
  url: String,
  protocol: String,
  sign_in: Option(Json),
  offers: List(Offer),
) -> String {
  let head =
    json.object([
      #("url", json.string(url)),
      #("protocol", json.string(protocol)),
      #("key", option.unwrap(sign_in, json.string("shared"))),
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
  let mode = case offer.mode {
    Reads -> "allow"
    Changes -> "ask"
    Destroys -> "ask_alone"
  }
  let every_text = json.object([#("type", json.string("string"))])
  let #(output, remark) = case offer.output_schema {
    Obeyed(schema) -> #(schema, [])
    Silent -> #(every_text, [])
    NotObeyed -> #(every_text, [
      #(
        "remark",
        json.string(
          "The tool describes its answers with a schema that Kumonren cannot obey. This one shows the model all of an answer.",
        ),
      ),
    ])
  }
  json.object([
    #("name", json.string(offer.name)),
    #("mode", json.string(mode)),
    #("description", json.string(offer.description)),
    #("input_schema", offer.input_schema),
    #("output_schema", output),
    ..remark
  ])
}
