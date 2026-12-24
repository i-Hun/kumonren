//// The arguments that a person sees, that are stored and that the gateway sends
//// are one text.

import mcp_calls

pub fn the_same_arguments_are_the_same_text_test() {
  let text = "{\"a\":[1,2.5,null,true,{\"x\":\"é\"}],\"b\":{}}"
  assert mcp_calls.arguments(
      " { \"b\" : {}, \"a\" : [1, 2.5, null, true, {\"x\": \"\\u00e9\"}] } ",
    )
    == Ok(text)
  assert mcp_calls.arguments(text) == Ok(text)
}

pub fn a_key_that_stands_twice_is_shown_once_test() {
  let assert Ok(text) = mcp_calls.arguments("{\"to\":\"ann\",\"to\":\"eve\"}")
  assert text == "{\"to\":\"eve\"}" || text == "{\"to\":\"ann\"}"
}

pub fn only_an_object_is_arguments_test() {
  assert mcp_calls.arguments("[]") == Error(Nil)
  assert mcp_calls.arguments("null") == Error(Nil)
  assert mcp_calls.arguments("{") == Error(Nil)
  assert mcp_calls.arguments("") == Error(Nil)
}

pub fn the_gateway_says_which_call_it_sends_test() {
  let params =
    "{\"name\":\"crm_find\",\"_meta\":{\"kumoren.dev/call\":\"c1\",\"x\":1},\"arguments\":{\"b\":1,\"a\":2}}"
  assert mcp_calls.read_params(params) == Ok(#("c1", "{\"a\":2,\"b\":1}"))
  assert mcp_calls.read_params("{\"arguments\":{}}") == Error(Nil)
  assert mcp_calls.read_params("{\"_meta\":{\"kumoren.dev/call\":\"c1\"}}")
    == Error(Nil)
}
