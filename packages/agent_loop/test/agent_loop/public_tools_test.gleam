//// The base tools through the public file only, as another package sees them.

import agent_loop
import gleam/list
import gleam/string

pub fn bash_tells_the_model_where_to_find_the_browser_example_test() -> Nil {
  let assert Ok(bash) =
    list.find(agent_loop.sandbox_tools(), fn(tool) { tool.name == "bash" })
  let recipe = "/usr/local/share/kumonren/browser.md"
  assert string.contains(bash.description, recipe)
}

pub fn bash_tells_the_model_how_to_extract_document_text_test() -> Nil {
  let assert Ok(bash) =
    list.find(agent_loop.sandbox_tools(), fn(tool) { tool.name == "bash" })
  let recipe = "cat /usr/local/share/kumonren/documents.md"
  assert string.contains(bash.description, recipe)
}

pub fn the_launcher_sees_the_opt_in_and_the_model_sees_only_status_test() -> Nil {
  let call =
    agent_loop.tool_call(
      id: "1",
      name: "bash",
      arguments: "{\"command\":\"kumonren-get bash health.sh\",\"timeout\":5}",
    )
  let run = fn(command, seconds) {
    assert command == "kumonren-get bash health.sh"
    assert seconds == 5
    Ok(agent_loop.sandbox_output("204", 0, agent_loop.exited, agent_loop.whole))
  }
  assert agent_loop.run_sandbox_tool(run, call)
    == agent_loop.returned("1", "204")
  // An older launcher may have run the prefix as an ordinary shell command.
  use output <- list.each([
    agent_loop.sandbox_output(
      "unexpected",
      0,
      agent_loop.exited,
      agent_loop.whole,
    ),
    agent_loop.sandbox_output("200", 127, agent_loop.exited, agent_loop.whole),
    agent_loop.sandbox_output("200", 0, agent_loop.exited, agent_loop.cut),
    agent_loop.sandbox_output("200", 0, agent_loop.timed_out, agent_loop.whole),
  ])
  assert agent_loop.run_sandbox_tool(fn(_, _) { Ok(output) }, call)
    == agent_loop.errored("1", "no HTTP status from the launcher")
}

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
