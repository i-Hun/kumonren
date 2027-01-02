//// Which part of an answer the model may see: only the fields that the JSON
//// schema of the result names, at every depth. Whatever it does not name is left
//// out, so a new field of a server reaches nobody. It limits successful answers:
//// why a tool failed is shown, unless `hideErrors` says otherwise. Pure.

import gleam/bit_array
import gleam/bool
import gleam/dict.{type Dict}
import gleam/dynamic/decode.{type Decoder}
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

/// A JSON schema that this module can fully obey. Only `decoder` builds one.
pub opaque type Schema {
  Schema(
    kinds: List(Kind),
    /// `enum`: the JSON of the only values allowed.
    only: Option(List(String)),
    properties: Dict(String, Schema),
    items: Option(Schema),
    /// `hideErrors`: the schema limits the words of a failure too.
    hides_errors: Bool,
  )
}

type Kind {
  Text
  Whole
  Number
  Boolean
  Null
  Object
  Array
}

/// The keywords that `show` obeys.
const checked = ["type", "enum", "properties", "items", "additionalProperties"]

/// Those that only say something: `format` is one in JSON schema too.
const remarks = [
  "$schema", "$comment", "title", "description", "default", "deprecated",
  "format", "examples", "readOnly", "required",
]

/// Takes no other keyword: a `pattern` that nobody checks, or a `writeOnly`, would
/// look like a guard.
pub fn decoder() -> Decoder(Schema) {
  use hides_errors <- decode.optional_field("hideErrors", False, decode.bool)
  use schema <- decode.map(part(["hideErrors"]))
  Schema(..schema, hides_errors:)
}

pub fn hides_errors(schema: Schema) -> Bool {
  schema.hides_errors
}

/// A schema or a part of one; `also` are keywords that the caller reads.
fn part(also: List(String)) -> Decoder(Schema) {
  use <- decode.recursive
  use fields <- decode.then(decode.dict(decode.string, decode.dynamic))
  let unknown =
    dict.keys(fields)
    |> list.sort(string.compare)
    |> list.find(fn(keyword) {
      !list.contains(checked, keyword)
      && !list.contains(remarks, keyword)
      && !list.contains(also, keyword)
    })
  case unknown {
    Ok(keyword) -> refused("a schema without \"" <> keyword <> "\"")
    Error(Nil) -> known_keywords()
  }
}

fn known_keywords() -> Decoder(Schema) {
  use kinds <- decode.field(
    "type",
    decode.one_of(decode.map(kind(), list.wrap), [decode.list(kind())]),
  )
  use only <- decode.optional_field("enum", None, optional(values()))
  use properties <- decode.optional_field(
    "properties",
    None,
    optional(properties()),
  )
  use items <- decode.optional_field("items", None, optional(part([])))
  use others <- decode.optional_field(
    "additionalProperties",
    False,
    decode.bool,
  )
  let is = list.contains(kinds, _)
  use <- bool.guard(others, refused("no additionalProperties"))
  let no_fields = is(Object) && properties == None
  use <- bool.guard(no_fields, refused("properties for an object"))
  use <- bool.guard(is(Array) && items == None, refused("items for an array"))
  let properties = option.unwrap(properties, dict.new())
  decode.success(Schema(kinds:, only:, properties:, items:, hides_errors: False))
}

/// One by one, so that an error names the field.
fn properties() -> Decoder(Dict(String, Schema)) {
  use fields <- decode.then(decode.dict(decode.string, decode.dynamic))
  let names = dict.keys(fields) |> list.sort(string.compare)
  use schemas, name <- list.fold(names, decode.success(dict.new()))
  use schemas <- decode.then(schemas)
  use schema <- decode.field(name, part([]))
  decode.success(dict.insert(schemas, name, schema))
}

fn optional(decoder: Decoder(a)) -> Decoder(Option(a)) {
  decode.map(decoder, Some)
}

/// The JSON of each value of an `enum`.
fn values() -> Decoder(List(String)) {
  use values <- decode.map(decode.list(scalar()))
  list.map(values, fn(value) { json.to_string(value.1) })
}

fn refused(expected: String) -> Decoder(Schema) {
  Schema(
    kinds: [],
    only: None,
    properties: dict.new(),
    items: None,
    hides_errors: False,
  )
  |> decode.failure(expected)
}

fn kind() -> Decoder(Kind) {
  use name <- decode.then(decode.string)
  case name {
    "string" -> decode.success(Text)
    "integer" -> decode.success(Whole)
    "number" -> decode.success(Number)
    "boolean" -> decode.success(Boolean)
    "null" -> decode.success(Null)
    "object" -> decode.success(Object)
    "array" -> decode.success(Array)
    _ -> decode.failure(Null, "a type of JSON schema")
  }
}

/// What a server gave back.
pub opaque type Value {
  /// The types that it has in a schema, and the value.
  Scalar(kinds: List(Kind), json: Json)
  Fields(Dict(String, Value))
  Items(List(Value))
}

/// Takes any JSON.
pub fn value() -> Decoder(Value) {
  use <- decode.recursive
  let single = {
    use #(kinds, json) <- decode.map(scalar())
    Scalar(kinds:, json:)
  }
  decode.one_of(single, [
    decode.map(decode.list(value()), Items),
    decode.map(decode.dict(decode.string, value()), Fields),
  ])
}

/// The value as it came, with sorted keys.
pub fn to_json(value: Value) -> Json {
  case value {
    Scalar(json:, ..) -> json
    Items(values) -> json.preprocessed_array(list.map(values, to_json))
    Fields(fields) ->
      dict.map_values(fields, fn(_, value) { to_json(value) })
      |> dict.to_list
      |> list.sort(fn(a, b) { string.compare(a.0, b.0) })
      |> json.object
  }
}

fn scalar() -> Decoder(#(List(Kind), Json)) {
  decode.one_of(of(decode.string, [Text], json.string), [
    of(decode.int, [Whole, Number], json.int),
    of(decode.float, [Number], json.float),
    of(decode.bool, [Boolean], json.bool),
    of(null(), [Null], fn(_) { json.null() }),
  ])
}

fn of(
  decoder: Decoder(a),
  kinds: List(Kind),
  write: fn(a) -> Json,
) -> Decoder(#(List(Kind), Json)) {
  use value <- decode.map(decoder)
  #(kinds, write(value))
}

fn null() -> Decoder(Nil) {
  use value <- decode.then(decode.optional(decode.string))
  case value {
    None -> decode.success(Nil)
    Some(_) -> decode.failure(Nil, "null")
  }
}

/// Bytes of a text that is read as JSON. The VM crashes on a number of a million
/// digits, and the gateway does not look into a text.
const text_limit = 262_144

/// What the model gets of an answer.
pub type Shown {
  Shown(text: String, extent: Extent)
  /// Nothing in the answer is what the schema describes.
  Hidden
}

/// Whether something of an answer is not shown.
pub type Extent {
  Complete
  Partial
}

/// Why the model may not see a value.
type NotShown {
  TextTooLong
  NotJson(error: json.DecodeError)
  NotInEnum
  OtherType
  FieldAbsent(name: String)
  ItemsNotDescribed
}

/// What the model may see of an answer. `structured` counts; without one the
/// text has to be the same as JSON. Only `{"type": "string"}` lets a text through
/// as it is.
pub fn show(
  schema: Schema,
  structured structured: Option(Value),
  text text: String,
) -> Shown {
  let plain = schema.kinds == [Text] && schema.only == None
  use <- bool.guard(plain, Shown(text:, extent: Complete))
  let answer = case structured {
    Some(value) -> Ok(value)
    None ->
      case bit_array.byte_size(<<text:utf8>>) > text_limit {
        True -> Error(TextTooLong)
        False -> json.parse(text, value()) |> result.map_error(NotJson)
      }
  }
  result.try(answer, allowed(schema, _))
  |> result.map(fn(part) { Shown(json.to_string(part.0), extent: part.1) })
  |> result.unwrap(Hidden)
}

/// The allowed part of a value and whether that is all of it, or an error when
/// the value is not one that the schema describes.
fn allowed(schema: Schema, value: Value) -> Result(#(Json, Extent), NotShown) {
  case value, schema.only {
    Scalar(kinds:, json:), only -> {
      let listed = case only {
        Some(values) -> list.contains(values, json.to_string(json))
        None -> True
      }
      use <- bool.guard(!listed, Error(NotInEnum))
      let described = list.any(kinds, list.contains(schema.kinds, _))
      use <- bool.guard(!described, Error(OtherType))
      Ok(#(json, Complete))
    }
    // An `enum` names no objects and no arrays.
    Fields(_), Some(_) | Items(_), Some(_) -> Error(NotInEnum)
    Fields(fields), None -> {
      use <- bool.guard(!list.contains(schema.kinds, Object), Error(OtherType))
      let shown =
        dict.to_list(schema.properties)
        |> list.sort(fn(a, b) { string.compare(a.0, b.0) })
        |> list.filter_map(fn(property) {
          use value <- result.try(
            dict.get(fields, property.0)
            |> result.replace_error(FieldAbsent(property.0)),
          )
          use #(json, extent) <- result.map(allowed(property.1, value))
          #(#(property.0, json), extent)
        })
      let extent =
        extent(dict.size(fields), shown: list.map(shown, fn(field) { field.1 }))
      let json = json.object(list.map(shown, fn(field) { field.0 }))
      Ok(#(json, extent))
    }
    Items(values), None -> {
      use <- bool.guard(!list.contains(schema.kinds, Array), Error(OtherType))
      use items <- result.map(option.to_result(schema.items, ItemsNotDescribed))
      let shown = list.filter_map(values, allowed(items, _))
      let extent =
        extent(list.length(values), shown: list.map(shown, fn(item) { item.1 }))
      let json = json.preprocessed_array(list.map(shown, fn(item) { item.0 }))
      #(json, extent)
    }
  }
}

/// Of a value with so many parts, when these are the shown ones.
fn extent(parts: Int, shown shown: List(Extent)) -> Extent {
  case list.length(shown) < parts || list.contains(shown, Partial) {
    True -> Partial
    False -> Complete
  }
}
