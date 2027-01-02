import gleam/string
import models

const baseline =
  "{\"messages\":[{\"role\":\"assistant\",\"content\":\"\",\"tool_calls\":[{\"id\":\"old\",\"type\":\"function\",\"function\":{\"name\":\"call_tool\",\"arguments\":\"{}\"}}]},{\"role\":\"tool\",\"tool_call_id\":\"old\",\"content\":\"earlier result\"},{\"role\":\"assistant\",\"content\":\"\",\"tool_calls\":[{\"id\":\"new\",\"type\":\"function\",\"function\":{\"name\":\"call_tool\",\"arguments\":\"{}\"}}]},{\"role\":\"tool\",\"tool_call_id\":\"new\",\"content\":\"generic error\"}]}"

pub fn only_the_latest_tool_result_can_be_replaced_test() -> Nil {
  let assert Ok(plain) = models.turn_input(baseline, [])
  assert models.turn_outbound(plain) == baseline
  let assert Ok(projected) =
    models.turn_input(baseline, [#("new", "synthetic diagnostic")])
  let outbound = models.turn_outbound(projected)
  assert string.contains(outbound, "synthetic diagnostic")
  assert string.contains(outbound, "earlier result")
  assert !string.contains(outbound, "generic error")
  let assert Error(models.InvalidInput) =
    models.turn_input(baseline, [#("old", "synthetic diagnostic")])
  assert models.turn_input(baseline, [#("new", "one"), #("new", "two")])
    == Error(models.InvalidInput)
}
