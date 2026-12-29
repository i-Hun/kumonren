//// The base tools with a fake sandbox: arguments, reports and limits.

import agent_loop
import agent_loop/ports.{type ToolCall, ToolCall}
import agent_loop/sandbox_tools/handler
import agent_loop/sandbox_tools/ports.{type Output, Output} as sandbox
import agent_loop/text
import agent_loop/tools
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/string

fn call(name: String, arguments: List(#(String, json.Json))) -> ToolCall {
  ToolCall("c1", name, json.to_string(json.object(arguments)))
}

/// The report of a call and the commands that reached the sandbox.
fn run(
  call: ToolCall,
  answer: Result(Output, sandbox.Failure),
) -> #(tools.ToolReport, List(#(String, Int))) {
  let commands = process.new_subject()
  let report =
    handler.run(
      sandbox.Sandbox(run: fn(command, seconds) {
        process.send(commands, #(own_text(command), seconds))
        answer
      }),
      call,
    )
  #(report, drain(commands))
}

/// The command without the line that tells what a restart ended.
fn own_text(command: String) -> String {
  case
    string.starts_with(command, "[ ! -d .kumonren/jobs ]"),
    string.split_once(command, "\n")
  {
    True, Ok(#(_, rest)) -> rest
    _, _ -> command
  }
}

fn drain(subject: process.Subject(a)) -> List(a) {
  case process.receive(subject, 0) {
    Ok(item) -> [item, ..drain(subject)]
    Error(Nil) -> []
  }
}

fn printed(text: String) -> Result(Output, sandbox.Failure) {
  Ok(Output(text:, exit_code: 0, ending: sandbox.Exited, extent: sandbox.Whole))
}

fn exited(text: String, code: Int) -> Result(Output, sandbox.Failure) {
  Ok(Output(
    text:,
    exit_code: code,
    ending: sandbox.Exited,
    extent: sandbox.Whole,
  ))
}

fn bash(command: String) -> ToolCall {
  call("bash", [#("command", json.string(command))])
}

pub fn only_tools_that_read_are_shared_test() -> Nil {
  assert list.map(handler.tools(), fn(tool) { #(tool.name, tool.mode) })
    == [
      #("read", tools.Shared),
      #("search", tools.Shared),
      #("write", tools.Exclusive),
      #("edit", tools.Exclusive),
      #("bash", tools.Exclusive),
      #("process", tools.Exclusive),
    ]
}

pub fn invalid_arguments_never_reach_the_sandbox_test() -> Nil {
  let text = json.string
  let calls = [
    ToolCall("c1", "read", "not json"),
    ToolCall("c1", "read", "[]"),
    call("nothing", []),
    call("read", []),
    call("read", [#("path", json.int(1))]),
    call("read", [#("path", text(""))]),
    call("read", [#("path", text("a\u{0000}b"))]),
    call("read", [#("path", text("a")), #("offset", json.int(0))]),
    call("read", [#("path", text("a")), #("limit", json.int(3001))]),
    call("write", [#("path", text("a"))]),
    call("edit", [
      #("path", text("a")),
      #("old_text", text("")),
      #("new_text", text("b")),
    ]),
    call("edit", [
      #("path", text("a")),
      #("old_text", text("b")),
      #("new_text", text("b")),
    ]),
    call("bash", [#("command", text(" "))]),
    call("bash", [#("command", text("ls")), #("timeout", json.int(601))]),
    call("search", [#("pattern", text(""))]),
    call("search", [#("pattern", text("a")), #("limit", json.int(0))]),
  ]
  list.each(calls, fn(call) {
    let assert Error(_) = agent_loop.sandbox_seconds(call)
    let assert #(tools.Errored("c1", _), []) = run(call, printed(""))
  })
}

pub fn sandbox_deadlines_allow_exactly_the_time_sent_to_the_sandbox_test() -> Nil {
  let wait = [#("action", json.string("wait")), #("id", json.int(1))]
  let command = #("command", json.string("sleep 1"))
  let calls = [
    call("read", [#("path", json.string("a"))]),
    bash("ls"),
    call("bash", [command, #("timeout", json.int(600))]),
    call("bash", [command, #("background", json.bool(True))]),
    call("process", wait),
    call("process", [#("timeout", json.int(590)), ..wait]),
  ]
  list.each(calls, fn(call) {
    let assert #(_, [#(_, seconds)]) = run(call, printed(""))
    assert agent_loop.sandbox_seconds(call) == Ok(seconds)
  })
  let invalid = call("process", [#("timeout", json.int(591)), ..wait])
  let assert Error(_) = agent_loop.sandbox_seconds(invalid)
  Nil
}

pub fn an_invalid_argument_is_named_test() -> Nil {
  let #(report, _) = run(call("read", [#("path", json.int(1))]), printed(""))
  let assert tools.Errored(_, message) = report
  assert string.contains(message, "path")
}

pub fn null_means_an_absent_optional_argument_test() -> Nil {
  let arguments = [
    #("command", json.string("ls")),
    #("timeout", json.null()),
  ]
  let #(_, commands) = run(call("bash", arguments), printed(""))
  assert commands == [#("ls", 300)]
}

pub fn a_command_over_the_limit_of_the_sandbox_is_not_sent_test() -> Nil {
  let arguments = [
    #("path", json.string("a")),
    #("content", json.string(string.repeat("'", 50_000))),
  ]
  let assert #(tools.Errored(_, message), []) =
    run(call("write", arguments), printed(""))
  assert string.contains(message, "too long")
}

pub fn bash_reports_the_exit_code_test() -> Nil {
  assert run(bash("x"), exited("no\n", 2)).0
    == tools.Returned("c1", "no\n[exit code 2]")
}

pub fn bash_reports_a_timeout_test() -> Nil {
  let answer =
    Ok(Output(
      text: "half",
      exit_code: 124,
      ending: sandbox.TimedOut,
      extent: sandbox.Whole,
    ))
  assert run(bash("x"), answer).0
    == tools.Errored("c1", "half\n[stopped after 300 seconds]")
}

pub fn long_output_keeps_both_ends_and_whole_characters_test() -> Nil {
  let text = "a" <> string.repeat("я", 60_000) <> "end"
  let assert #(tools.Returned(_, content), _) = run(bash("x"), printed(text))
  assert string.code_unit_size(content) <= text.report_limit
  assert string.starts_with(content, "aяя")
  assert string.ends_with(content, "яend\n[exit code 0]")
  assert string.contains(content, "bytes left out")
  assert !string.contains(content, "\u{FFFD}")
}

pub fn output_cut_by_the_sandbox_says_that_its_end_is_missing_test() -> Nil {
  let answer =
    Ok(Output(
      text: "y\n",
      exit_code: 141,
      ending: sandbox.Exited,
      extent: sandbox.Cut,
    ))
  let assert #(tools.Returned(_, content), _) = run(bash("x"), answer)
  assert string.contains(content, "end is missing")
}

pub fn a_long_error_is_bounded_test() -> Nil {
  let answer = Error(sandbox.Refused(string.repeat("x", 200_000)))
  let assert #(tools.Errored(_, message), _) = run(bash("x"), answer)
  assert string.code_unit_size(message) <= text.report_limit
}

pub fn an_unknown_outcome_is_not_called_a_failure_test() -> Nil {
  let assert #(tools.Errored(_, message), commands) =
    run(bash("x"), Error(sandbox.Unavailable))
  assert string.contains(message, "may have run")
  assert list.length(commands) == 1
}

pub fn a_stopped_sandbox_says_that_nothing_ran_test() -> Nil {
  let assert #(tools.Errored(_, message), _) =
    run(bash("x"), Error(sandbox.NotRunning))
  assert string.contains(message, "did not run")
}
