//// The base tools through the public file only, as another package sees them.

import agent_loop
import gleam/list
import gleam/string

pub fn a_call_becomes_one_command_in_the_sandbox_test() -> Nil {
  let run = fn(command, seconds) {
    assert string.ends_with(command, "\nls")
    assert seconds == 5
    Ok(agent_loop.sandbox_output(
      text: "a\n",
      exit_code: 0,
      ending: agent_loop.exited,
      extent: agent_loop.whole,
    ))
  }
  let call =
    agent_loop.tool_call(
      id: "1",
      name: "bash",
      arguments: "{\"command\":\"ls\",\"timeout\":5}",
    )
  assert agent_loop.run_sandbox_tool(run, call)
    == agent_loop.returned("1", "a\n[exit code 0]")
  assert list.length(agent_loop.sandbox_tools()) == 6
}
