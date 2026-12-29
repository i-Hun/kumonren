//// A program of `run_script` computes between its calls and writes nothing in
//// the journal meanwhile. It is not stalled.

import gleam/option.{None, Some}
import hub/mcp/tools_support
import hub/send_support as sends
import hub/turn_progress_test as progress_test
import turn_progress as progress

pub fn a_program_that_computes_after_a_call_is_not_stalled_test() -> Nil {
  use hub <- tools_support.hub(tools_support.Works)
  let #(_, turn) = sends.claimed(hub.context)
  let script = "{\"script\":\"print(1)\"}"
  progress_test.write(
    hub.context,
    turn,
    "run",
    progress_test.start("run_script", script),
  )
  // The call of the program returns, and the program goes on computing.
  assert sends.content(tools_support.call(hub, turn, "c1/1", "find", "{}"))
    == "worked"
  progress_test.inspect(hub.context, turn, 1)
  assert progress.warning(hub.database, turn.id) == Ok(None)
  // With the program over the turn is watched as before.
  progress_test.write(hub.context, turn, "result", [
    progress_test.result_event("c1", "1"),
  ])
  progress_test.inspect(hub.context, turn, 1)
  let assert Ok(Some(progress.Warning("tool_result", "no_progress"))) =
    progress.warning(hub.database, turn.id)
  Nil
}
