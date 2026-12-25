//// What the model may see of an answer, and which schemas may be published.

import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import mcp_calls/output_schema.{Complete, Hidden, Partial, Shown}

/// An address book with objects inside of objects and arrays.
const book =
  "{
  \"$schema\": \"https://json-schema.org/draft/2020-12/schema\",
  \"type\": \"object\",
  \"description\": \"A page of customers\",
  \"required\": [\"customers\"],
  \"additionalProperties\": false,
  \"properties\": {
    \"total\": {\"type\": \"integer\"},
    \"next\": {\"type\": [\"string\", \"null\"]},
    \"customers\": {\"type\": \"array\", \"items\": {
      \"type\": \"object\",
      \"properties\": {
        \"id\": {\"type\": \"integer\"},
        \"state\": {\"type\": \"string\", \"enum\": [\"new\", \"old\"]},
        \"deal\": {\"type\": \"object\", \"properties\": {
          \"sum\": {\"type\": \"number\"},
          \"tags\": {\"type\": \"array\", \"items\": {\"type\": \"string\"}}
        }}
      }
    }}
  }
}"

fn show(schema: String, answer: String) -> output_schema.Shown {
  let assert Ok(schema) = json.parse(schema, output_schema.decoder())
  let assert Ok(value) = json.parse(answer, output_schema.value())
  let shown = output_schema.show(schema, structured: Some(value), text: answer)
  // The same as a text gives the same.
  assert output_schema.show(schema, structured: None, text: answer) == shown
  shown
}

pub fn an_answer_that_fits_is_shown_whole_test() -> Nil {
  let answer =
    "{\"customers\":[{\"deal\":{\"sum\":1.5,\"tags\":[\"a\",\"b\"]},\"id\":7,\"state\":\"new\"}],\"next\":null,\"total\":1}"
  assert show(book, answer) == Shown(answer, extent: Complete)
}

pub fn a_field_that_the_schema_does_not_name_is_left_out_test() -> Nil {
  let shown = fn(answer: String, wanted: String) -> Nil {
    assert show(book, answer) == Shown(wanted, extent: Partial)
    Nil
  }
  shown("{\"total\":1,\"owner\":\"SECRET\"}", "{\"total\":1}")
  shown(
    "{\"customers\":[{\"id\":7,\"name\":\"SECRET\"},{\"id\":8,\"kin\":[{\"id\":\"SECRET\"}]}]}",
    "{\"customers\":[{\"id\":7},{\"id\":8}]}",
  )
  shown(
    "{\"customers\":[{\"deal\":{\"sum\":2,\"payer\":{\"sum\":\"SECRET\"}}}]}",
    "{\"customers\":[{\"deal\":{\"sum\":2}}]}",
  )
  // The name of a field can be a value too.
  shown("{\"SECRET\":{\"total\":1}}", "{}")
}

pub fn a_value_of_another_type_is_left_out_test() -> Nil {
  let shown = fn(answer: String, wanted: String) -> Nil {
    assert show(book, answer) == Shown(wanted, extent: Partial)
    Nil
  }
  shown("{\"total\":\"SECRET\"}", "{}")
  shown("{\"total\":1.5}", "{}")
  shown("{\"total\":{\"name\":\"SECRET\"}}", "{}")
  shown("{\"next\":[\"SECRET\"]}", "{}")
  shown("{\"next\":true}", "{}")
  shown("{\"customers\":\"SECRET\"}", "{}")
  shown("{\"customers\":{\"id\":1}}", "{}")
  shown(
    "{\"customers\":[\"SECRET\",[{\"id\":1}],{\"id\":2}]}",
    "{\"customers\":[{\"id\":2}]}",
  )
  shown(
    "{\"customers\":[{\"deal\":{\"tags\":[\"a\",{\"b\":\"SECRET\"},7]}}]}",
    "{\"customers\":[{\"deal\":{\"tags\":[\"a\"]}}]}",
  )
  shown("{\"customers\":[{\"state\":\"SECRET\"}]}", "{\"customers\":[{}]}")
}

pub fn an_answer_that_is_something_else_is_hidden_test() -> Nil {
  assert show(book, "[{\"total\":1}]") == Hidden
  assert show(book, "\"SECRET\"") == Hidden
  assert show("{\"type\":\"integer\"}", "\"SECRET\"") == Hidden
  assert show("{\"type\":\"integer\"}", "7") == Shown("7", extent: Complete)
  let list = "{\"type\":\"array\",\"items\":{\"type\":\"boolean\"}}"
  assert show(list, "[true,\"SECRET\",false]")
    == Shown("[true,false]", extent: Partial)
  assert show("{\"type\":\"object\",\"enum\":[1],\"properties\":{}}", "{}")
    == Hidden
}

pub fn only_a_schema_of_a_text_lets_a_text_through_test() -> Nil {
  let show = fn(schema: String, text: String) -> output_schema.Shown {
    let assert Ok(schema) = json.parse(schema, output_schema.decoder())
    output_schema.show(schema, structured: None, text:)
  }
  assert show(book, "customer 7 is SECRET") == Hidden
  assert show(book, "") == Hidden
  let text = "{\"type\":\"string\"}"
  assert show(text, "{\"any\":\"text\"}")
    == Shown("{\"any\":\"text\"}", extent: Complete)
  assert show("{\"type\":\"string\",\"enum\":[\"open\"]}", "SECRET") == Hidden
}

/// The VM crashes on a number of a million digits.
pub fn a_long_text_is_not_read_as_json_test() -> Nil {
  let assert Ok(schema) =
    json.parse("{\"type\":\"integer\"}", output_schema.decoder())
  let text = string.repeat("7", 262_145)
  assert output_schema.show(schema, structured: None, text:) == Hidden
}

pub fn many_fields_keep_their_order_test() -> Nil {
  let fields =
    list.repeat(Nil, 50)
    |> list.index_map(fn(_, index) { "f" <> int.to_string(100 + index) })
  let object = fn(value: String) -> String {
    let fields = list.map(fields, fn(name) { "\"" <> name <> "\":" <> value })
    "{" <> string.join(fields, ",") <> "}"
  }
  let schema =
    "{\"type\":\"object\",\"properties\":"
    <> object("{\"type\":\"integer\"}")
    <> "}"
  assert show(schema, object("1")) == Shown(object("1"), extent: Complete)
}

pub fn a_schema_that_would_not_be_obeyed_is_refused_test() -> Nil {
  let problem = fn(schema: String) -> String {
    case json.parse(schema, output_schema.decoder()) {
      Error(json.UnableToDecode([error, ..])) ->
        string.join(error.path, ".") <> ": " <> error.expected
      other -> "not refused: " <> string.inspect(other)
    }
  }
  assert problem("{\"type\":\"string\",\"pattern\":\"^a\"}")
    == ": a schema without \"pattern\""
  assert problem("{\"type\":\"string\",\"writeOnly\":true}")
    == ": a schema without \"writeOnly\""
  assert problem("{\"$ref\":\"#/$defs/a\"}") == ": a schema without \"$ref\""
  assert problem("{}") == "type: Field"
  assert problem("true") == ": Dict"
  assert problem("{\"type\":\"text\"}") == "type: a type of JSON schema"
  assert problem("{\"type\":\"object\"}") == ": properties for an object"
  assert problem("{\"type\":[\"array\",\"null\"]}") == ": items for an array"
  assert problem(
      "{\"type\":\"object\",\"properties\":{},\"additionalProperties\":true}",
    )
    == ": no additionalProperties"
  assert problem(
      "{\"type\":\"object\",\"properties\":{\"a\":{\"type\":\"array\",\"items\":{\"anyOf\":[]}}}}",
    )
    == "properties.a.items: a schema without \"anyOf\""
}
