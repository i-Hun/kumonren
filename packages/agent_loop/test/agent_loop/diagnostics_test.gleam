//// The errors of an edit, with a fake sandbox: which commands run and what the
//// report says.

import agent_loop
import agent_loop/ports.{type ToolCall, ToolCall}
import agent_loop/sandbox_tools/ports.{type Output, Output} as sandbox
import agent_loop/tools
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/string

/// Which of the three commands of an edit this is.
type Step {
  Keep
  Change
  Check
}

fn step(command: String) -> Step {
  case
    string.contains(command, "coproc"),
    string.contains(command, "cp -- \"$1\" \"$2\"")
  {
    True, _ -> Check
    False, True -> Keep
    False, False -> Change
  }
}

/// The report of a call and the steps that reached the sandbox.
fn run(
  call: ToolCall,
  answer: fn(Step) -> Result(Output, sandbox.Failure),
) -> #(tools.ToolReport, List(#(Step, Int))) {
  let steps = process.new_subject()
  let report =
    agent_loop.run_sandbox_tool(
      fn(command, seconds) {
        process.send(steps, #(step(command), seconds))
        answer(step(command))
      },
      call,
    )
  #(report, drain(steps))
}

fn drain(subject: process.Subject(a)) -> List(a) {
  case process.receive(subject, 0) {
    Ok(item) -> [item, ..drain(subject)]
    Error(Nil) -> []
  }
}

fn printed(text: String) -> Result(Output, sandbox.Failure) {
  exited(text, 0)
}

fn exited(text: String, code: Int) -> Result(Output, sandbox.Failure) {
  Ok(Output(
    text:,
    exit_code: code,
    ending: sandbox.Exited,
    extent: sandbox.Whole,
  ))
}

fn write(path: String) -> ToolCall {
  let arguments = [
    #("path", json.string(path)),
    #("content", json.string("x = 1\n")),
  ]
  ToolCall("c1", "write", json.to_string(json.object(arguments)))
}

fn edit_arguments(path: String) -> String {
  json.to_string(
    json.object([
      #("path", json.string(path)),
      #("old_text", json.string("a")),
      #("new_text", json.string("b")),
    ]),
  )
}

const errors = "line 1, column 5: no such name\n"

fn answers(step: Step) -> Result(Output, sandbox.Failure) {
  case step {
    Keep -> printed("")
    Change -> printed("0\n")
    Check -> printed(errors)
  }
}

fn content(report: tools.ToolReport) -> String {
  case report {
    tools.Returned(_, content)
    | tools.Diagnosed(_, content, _)
    | tools.Errored(_, content)
    | tools.Showed(_, content, _) -> content
    tools.Aborted(_) | tools.NeedsHuman(_) -> ""
  }
}

pub fn the_errors_follow_the_report_of_the_edit_test() -> Nil {
  let edit = ToolCall("c1", "edit", edit_arguments("a.ts"))
  list.each([write("src/a.py"), edit], fn(call) {
    let #(plain, _) =
      run(call, fn(step) {
        case step {
          Check -> printed("")
          Keep | Change -> answers(step)
        }
      })
    let #(report, steps) = run(call, answers)
    assert report
      == tools.Returned(
        "c1",
        content(plain)
          <> "\nThis edit introduced errors:\nline 1, column 5: no such name",
      )
    assert steps == [#(Keep, 30), #(Change, 60), #(Check, 30)]
    assert !string.contains(content(plain), "introduced")
  })
}

pub fn a_file_no_server_reads_costs_no_command_test() -> Nil {
  use path <- list.each(["notes.txt", "a.c", "go.mod", "Cargo.toml", "a.class"])
  let #(_, steps) = run(write(path), answers)
  assert steps == [#(Change, 60)]
}

pub fn without_a_copy_there_is_no_check_test() -> Nil {
  let failures = [
    exited("cp: no space", 1),
    Error(sandbox.Unavailable),
    Error(sandbox.NotRunning),
  ]
  list.each(failures, fn(failure) {
    let #(report, steps) =
      run(write("a.py"), fn(step) {
        case step {
          Keep -> failure
          Change | Check -> answers(step)
        }
      })
    let assert tools.Returned(_, text) = report
    assert !string.contains(text, "introduced")
    assert steps == [#(Keep, 30), #(Change, 60)]
  })
}

pub fn an_edit_that_fails_is_not_checked_test() -> Nil {
  let #(report, steps) =
    run(ToolCall("c1", "edit", edit_arguments("a.py")), fn(step) {
      case step {
        Change -> exited("", 80)
        Keep | Check -> answers(step)
      }
    })
  let assert tools.Errored(..) = report
  assert list.map(steps, fn(s) { s.0 }) == [Keep, Change]
}

pub fn a_check_that_fails_leaves_the_report_as_it_was_test() -> Nil {
  let #(plain, _) =
    run(write("a.py"), fn(step) {
      case step {
        Check -> printed("")
        Keep | Change -> answers(step)
      }
    })
  let failures = [
    exited("jq: error", 5),
    Ok(Output(errors, 0, sandbox.TimedOut, sandbox.Whole)),
    Error(sandbox.Unavailable),
    Error(sandbox.NotRunning),
    Error(sandbox.Refused("no")),
  ]
  list.each(failures, fn(failure) {
    let #(report, _) =
      run(write("a.py"), fn(step) {
        case step {
          Check -> failure
          Keep | Change -> answers(step)
        }
      })
    assert report == plain
  })
}

pub fn the_time_of_the_check_counts_for_the_call_test() -> Nil {
  assert agent_loop.sandbox_seconds(write("a.py")) == Ok(120)
  assert agent_loop.sandbox_seconds(write("a.txt")) == Ok(60)
}
