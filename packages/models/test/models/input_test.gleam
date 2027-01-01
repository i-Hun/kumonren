//// What a paid request may hold.

import gleam/list
import gleam/string
import models/input

/// Open models write such names. The loop answers that there is no such tool;
/// the next request then carries the call and has to be taken.
pub fn a_past_call_with_an_odd_name_is_cleaned_and_not_refused_test() -> Nil {
  use #(written, read) <- list.each([
    #("functions.bash:0", "functions.bash_0"),
    #("bash<|channel|>commentary", "bash__channel__commentary"),
    #(string.repeat("a", 70), string.repeat("a", 64)),
    #("", "unknown"),
  ])
  let text =
    "{\"messages\":[{\"role\":\"assistant\",\"content\":\"\",\"tool_calls\":[{\"id\":\"c1\",\"type\":\"function\",\"function\":{\"name\":\""
    <> written
    <> "\",\"arguments\":\"{}\"}}]}]}"
  let assert Ok(checked) = input.parse(text)
  assert input.content(checked).messages
    == [input.Assistant("", "", [input.ToolCall("c1", read, "{}")])]
}

pub fn a_declared_tool_with_an_odd_name_is_still_refused_test() -> Nil {
  let text =
    "{\"messages\":[],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"bash:0\",\"description\":\"\",\"parameters\":{}}}]}"
  assert input.parse(text) == Error(input.InvalidToolName("bash:0"))
}
