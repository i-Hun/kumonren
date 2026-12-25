//// The arguments that a person sees, that are stored and that the gateway sends
//// are one text.

import gleam/result
import mcp_calls

fn arguments(text: String) -> Result(String, Nil) {
  mcp_calls.read_call("{\"tool\":\"crm/find\",\"arguments\":" <> text <> "}")
  |> result.map(fn(call) {
    assert call.0 == "crm/find"
    call.1
  })
}

pub fn the_same_arguments_are_the_same_text_test() -> Nil {
  let text = "{\"a\":[1,2.5,null,true,{\"x\":\"é\"}],\"b\":{}}"
  assert arguments(
      " { \"b\" : {}, \"a\" : [1, 2.5, null, true, {\"x\": \"\\u00e9\"}] } ",
    )
    == Ok(text)
  assert arguments(text) == Ok(text)
}

pub fn a_key_that_stands_twice_is_shown_once_test() -> Nil {
  let assert Ok(text) = arguments("{\"to\":\"ann\",\"to\":\"eve\"}")
  assert text == "{\"to\":\"eve\"}" || text == "{\"to\":\"ann\"}"
}

pub fn only_an_object_is_arguments_test() -> Nil {
  assert arguments("[]") == Error(Nil)
  assert arguments("null") == Error(Nil)
  assert arguments("{") == Error(Nil)
  assert mcp_calls.read_call("{\"arguments\":{}}") == Error(Nil)
  assert mcp_calls.read_call("{\"tool\":\"crm/find\"}") == Error(Nil)
}

pub fn a_list_has_a_call_on_each_line_test() -> Nil {
  let first = "{\"tool\":\"crm/find\",\"arguments\":{\"b\":1,\"a\":\"x\\ny\"}}"
  let second = "{\"arguments\":{},\"tool\":\"crm/drop\"}"
  assert mcp_calls.read_calls(first <> "\n\n" <> second <> "\r\n")
    == Ok([
      #("crm/find", "{\"a\":\"x\\ny\",\"b\":1}"),
      #("crm/drop", "{}"),
    ])
  assert mcp_calls.read_calls(first <> "\n \n" <> "{}") == Error(3)
  assert mcp_calls.read_calls("\n") == Ok([])
}

pub fn the_gateway_says_which_call_it_sends_test() -> Nil {
  let params =
    "{\"name\":\"crm_find\",\"_meta\":{\"kumonren.dev/call\":\"c1\",\"x\":1},\"arguments\":{\"b\":1,\"a\":2}}"
  assert mcp_calls.read_params(params) == Ok(#("c1", "{\"a\":2,\"b\":1}"))
  assert mcp_calls.read_params("{\"arguments\":{}}") == Error(Nil)
  assert mcp_calls.read_params("{\"_meta\":{\"kumonren.dev/call\":\"c1\"}}")
    == Error(Nil)
}

/// The gateway would change the last digits, and no yes would fit.
pub fn a_number_that_the_gateway_may_change_is_refused_test() -> Nil {
  assert arguments("{\"a\":0.123456789012345,\"b\":-1.5e23}")
    == Ok("{\"a\":0.123456789012345,\"b\":-1.5e23}")
  assert arguments("{\"a\":1.5e24}") == Error(Nil)
  assert arguments("{\"a\":1.5e-22}") == Error(Nil)
  assert arguments("{\"a\":123456789012345.0}")
    == Ok("{\"a\":123456789012345.0}")
  assert arguments("{\"a\":8200568345929660.0}") == Error(Nil)
  assert arguments("{\"a\":[94.52706955539223]}") == Error(Nil)
  assert arguments("{\"a\":9223372036854775807}")
    == Ok("{\"a\":9223372036854775807}")
  assert arguments("{\"a\":9223372036854775808}") == Error(Nil)
}
