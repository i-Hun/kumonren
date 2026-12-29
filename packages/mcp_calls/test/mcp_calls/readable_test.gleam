//// What a person reads of the arguments of a call.

import gleam/list
import gleam/string
import mcp_calls/readable

fn read(arguments: String) -> String {
  readable.lines(arguments) |> string.join("\n")
}

pub fn a_person_reads_fields_and_long_texts_test() -> Nil {
  let arguments =
    "{\"actions\":[{\"content\":\"def total():\\n\\treturn 3\\n\",\"path\":\"price.py\"},{\"path\":\"old.py\"}],\"branch\":\"fix-total\",\"draft\":false,\"labels\":[\"bug\",\"now\"],\"options\":{\"depth\":2,\"rate\":0.5},\"parent\":null}"
  assert read(arguments) == "actions:
  - content:
      | def total():
      | \treturn 3
      | 
    path: price.py
  - path: old.py
branch: fix-total
draft: false
labels:
  - bug
  - now
options:
  depth: 2
  rate: 0.5
parent: null"
}

/// Whoever says yes to one of them must not get the other.
pub fn different_arguments_look_different_test() -> Nil {
  let texts =
    list.map(
      [
        "{\"a\":\"5\"}", "{\"a\":5}", "{\"a\":\"true\"}", "{\"a\":true}",
        "{\"a\":\"null\"}", "{\"a\":null}", "{\"a\":\"\"}", "{\"a\":[]}",
        "{\"a\":\"[]\"}", "{\"a\":{}}", "{\"a\":\"{}\"}", "{\"a\":\"b\"}",
        "{\"a\":\"\\\"b\\\"\"}", "{\"a\":\" b\"}", "{\"a\":\"b \"}",
        "{\"a\":[\"b\"]}", "{\"a\":[[\"b\"]]}", "{\"a\":[\"- b\"]}",
        "{\"a\":\"- b\"}", "{\"a\":[{\"b\":\"c\"}]}", "{\"a\":[\"b: c\"]}",
        "{\"a\":\"b: c\"}", "{\"a: b\":\"c\"}", "{\"a\":{\"b\":\"c\"}}",
        "{\"a\":\"b\\nc: d\"}", "{\"a\":\"b\",\"c\":\"d\"}",
        "{\"a\":\"b\\r\\nc: d\"}", "{\"a\":[\"b\\nc\"]}",
        "{\"a\":[\"| b\",\"| c\"]}", "{\"a\":\"| b\"}", "{\"a\":\"b\\tc\"}",
        "{\"a\":\"b c\"}", "{\"a\":\"b\\u001bc\"}", "{\"* a\":\"b\"}",
      ],
      read,
    )
  assert list.unique(texts) == texts
  // Nor does a person see an end of a line, or a character without a shape.
  assert read("{\"a\":\"b \"}") == "a: \"b \""
  assert read("{\"a\":\"b\\u001bc\\nd\"}") == "a: \"b\\u001Bc\\nd\""
}

/// A text cannot end its field, or the call that it belongs to.
pub fn a_text_stays_inside_of_its_field_test() -> Nil {
  use text <- list.each([
    "one\\n2. mail/send", "one\\r2. mail/send", "\\n\\n", "\\n* needs no yes",
  ])
  let assert [first, ..rest] = readable.lines("{\"a\":\"" <> text <> "\"}")
  assert string.starts_with(first, "a:")
  assert !string.contains(first, "\r")
  assert list.all(rest, string.starts_with(_, "  | "))
}
