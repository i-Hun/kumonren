import gleam/option.{None, Some}
import hub/loop_verdict

pub fn only_a_whole_untruncated_no_tool_verdict_controls_the_loop_test() -> Nil {
  assert loop_verdict.read(
      "{\"content\":\" STOP \",\"tool_calls\":[],\"cut\":false}",
    )
    == Some(loop_verdict.Met)
  assert loop_verdict.read("{\"content\":\"CONTINUE\",\"tool_calls\":[]}")
    == Some(loop_verdict.Unmet)
  assert loop_verdict.read("STOP") == None
  assert loop_verdict.read(
      "{\"content\":\"STOP since done\",\"tool_calls\":[]}",
    )
    == None
  assert loop_verdict.read("{\"content\":\"STOP\",\"tool_calls\":[{}]}") == None
  assert loop_verdict.read(
      "{\"content\":\"STOP\",\"tool_calls\":[],\"cut\":true}",
    )
    == None
  assert loop_verdict.read("{\"content\":\"STOP\"}") == None
}
