import agent_loop
import engine/commands
import engine/hub_client
import engine/launcher
import engine/personal
import engine/personal_script
import engine/worktree_scope
import gleam/string

/// The tools of the hub for the agent with a sandbox.
const hub_tools = [
  "call_tools", "run_script", "tasks", "skills", "ask", "ask_agent",
  "task_comment", "split_task", "control_executor", "find_tools",
  "describe_tool", "call_tool", "schedule", "wake", "recall", "session_search",
  "conversation_mode", "remember", "read_result", "send_file", "get_file",
  "task_checkout", "task_change", "browser_open", "browser_read",
  "browser_click", "browser_type", "browser_sign_in",
]

/// Every turn starts with these, before a provider has counted them. The hub
/// proves that so many bytes fit a window of 32 000 (`history_api_test`).
pub fn the_fixed_part_of_a_turn_stays_small_test() -> Nil {
  let silent =
    launcher.Launcher(
      run: fn(_, _) {
        Ok(agent_loop.sandbox_output(
          text: "",
          exit_code: 0,
          ending: agent_loop.exited,
          extent: agent_loop.whole,
        ))
      },
      start: fn() { Ok(Nil) },
      keyed: fn(_, _, _) { panic as "unexpected keyed command" },
      resume_keyed: fn(_) { panic as "unexpected keyed resume" },
      stop: fn() { Ok(Nil) },
      state: fn() { Ok(launcher.Running) },
    )
  let turn = hub_client.Turn(..personal_script.claimed, tools: hub_tools)
  let agent =
    personal.assignment(
      fn(_) { Ok(#(200, "{}")) },
      turn,
      silent,
      commands.start(open: 0),
      worktree_scope.Home,
    )
  assert string.code_unit_size(agent_loop.tools_json(agent.tools)) <= 30_000
  assert string.code_unit_size(agent_loop.messages_json(agent.opening)) <= 6000
}
