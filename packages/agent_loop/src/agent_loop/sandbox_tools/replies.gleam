//// Ported from oh-my-pi (MIT, © Mario Zechner, Can Bölük,
//// Stencil Labs, Inc.):
//// packages/coding-agent/src/tools/read.ts, commit 268d05b.
//// packages/coding-agent/src/tools/grep.ts, commit 268d05b.
//// packages/coding-agent/src/tools/bash.ts, commit 268d05b.
//// packages/coding-agent/src/edit/magic-tools.ts, commit 268d05b.
////
//// What the model reads after a command: whole lines, where to go on, and why
//// something did not work. Pure.

import agent_loop/sandbox_tools/commands
import agent_loop/sandbox_tools/domain.{type Request}
import agent_loop/sandbox_tools/ports.{type Output}
import agent_loop/sandbox_tools/processes
import agent_loop/text
import gleam/int
import gleam/list
import gleam/string

/// Room for the notes of a report.
const notes = 300

/// Why a call is a failure for the model.
pub type Problem {
  /// Bash was stopped by its time limit. `room` is for its report.
  BashStopped(output: Output, seconds: Int, room: Int)
  /// Any other tool was.
  Stopped(seconds: Int)
  NotText(path: String)
  NoFile(path: String)
  EndsBefore(offset: Int)
  OldTextNotFound(path: String, old: String)
  OldTextNotUnique(path: String)
  NoEditAnswer(printed: String)
  TooManyProcesses
  NoProcess(id: Int)
  CommandFailed(printed: String, exit_code: Int)
}

/// What to tell the model.
pub fn problem_to_string(problem: Problem) -> String {
  case problem {
    BashStopped(output:, seconds:, room:) -> bash(output, seconds, room)
    Stopped(seconds:) ->
      "stopped after "
      <> int.to_string(seconds)
      <> " seconds; a change may be incomplete"
    NotText(path:) -> path <> " is not UTF-8 text: use bash to inspect it"
    NoFile(path:) -> path <> " is missing or not a regular file"
    EndsBefore(offset:) ->
      "the file ends before offset " <> int.to_string(offset)
    OldTextNotFound(path:, ..) ->
      "old_text not found in "
      <> path
      <> ": it must match exactly, with spaces and line ends"
    OldTextNotUnique(path:) ->
      "old_text occurs more than once in "
      <> path
      <> ": add lines around it until it is unique"
    NoEditAnswer(printed:) ->
      "the edit gave no answer: read the file\n" <> printed
    TooManyProcesses ->
      "already "
      <> int.to_string(processes.running_limit)
      <> " processes run: stop one first"
    NoProcess(id:) -> "there is no process " <> int.to_string(id)
    CommandFailed(printed:, exit_code:) ->
      printed <> "\n[exit code " <> int.to_string(exit_code) <> "]"
  }
}

/// The report of a tool, at most `limit` bytes. For bash any exit code is a
/// report and only the time limit is a failure.
pub fn reply(
  request: Request,
  output: Output,
  seconds: Int,
  limit: Int,
) -> Result(String, Problem) {
  case request, output.ending, output.exit_code {
    // A command stopped by its time limit is a failure, unlike any exit code.
    domain.Bash(..), ports.TimedOut, _ ->
      Error(BashStopped(output:, seconds:, room: limit))
    domain.Bash(..), ports.Exited, _ -> Ok(bash(output, seconds, limit))
    domain.Start(..), ports.Exited, 0 -> Ok(started(output.text))
    domain.Start(..), ports.Exited, code if code == processes.too_many ->
      Error(TooManyProcesses)
    domain.Processes, ports.Exited, 0 -> Ok(listed(output.text))
    domain.Output(..), ports.Exited, 0
    | domain.Await(..), ports.Exited, 0
    | domain.Kill(..), ports.Exited, 0
    -> Ok(output.text)
    domain.Output(id:), ports.Exited, code
    | domain.Await(id:, ..), ports.Exited, code
    | domain.Kill(id:), ports.Exited, code
      if code == processes.no_process
    -> Error(NoProcess(id:))
    domain.Start(..), ports.Exited, _
    | domain.Processes, ports.Exited, _
    | domain.Output(..), ports.Exited, _
    | domain.Await(..), ports.Exited, _
    | domain.Kill(..), ports.Exited, _
    | domain.Start(..), ports.TimedOut, _
    | domain.Processes, ports.TimedOut, _
    | domain.Output(..), ports.TimedOut, _
    | domain.Await(..), ports.TimedOut, _
    | domain.Kill(..), ports.TimedOut, _
    -> Error(CommandFailed(printed: output.text, exit_code: output.exit_code))
    domain.Read(..), ports.TimedOut, _
    | domain.Search(..), ports.TimedOut, _
    | domain.Write(..), ports.TimedOut, _
    | domain.Edit(..), ports.TimedOut, _
    -> Error(Stopped(seconds:))
    domain.Read(offset:, limit: lines, ..), ports.Exited, 0 ->
      read(output.text, offset, lines, limit)
    domain.Read(path:, ..), ports.Exited, code if code == commands.not_text ->
      Error(NotText(path:))
    domain.Search(limit: matches, ..), ports.Exited, 0
    | domain.Search(limit: matches, ..), ports.Exited, 141
    -> Ok(search(output, matches, limit))
    domain.Search(..), ports.Exited, 1 -> Ok("no matches")
    domain.Write(path:, content:), ports.Exited, 0 ->
      Ok(
        "wrote "
        <> int.to_string(string.code_unit_size(content))
        <> " bytes to "
        <> path,
      )
    domain.Edit(path:, ..), ports.Exited, 0 -> edited(path, output.text)
    domain.Edit(path:, old:, ..), ports.Exited, code
      if code == commands.not_found
    -> Error(OldTextNotFound(path:, old:))
    domain.Edit(path:, ..), ports.Exited, code if code == commands.not_unique ->
      Error(OldTextNotUnique(path:))
    domain.Read(path:, ..), ports.Exited, code
    | domain.Edit(path:, ..), ports.Exited, code
      if code == commands.no_file
    -> Error(NoFile(path:))
    domain.Read(..), ports.Exited, code
    | domain.Search(..), ports.Exited, code
    | domain.Write(..), ports.Exited, code
    | domain.Edit(..), ports.Exited, code
    -> Error(CommandFailed(printed: output.text, exit_code: code))
  }
}

/// The number is the last line; before it a restart may have been told.
fn started(printed: String) -> String {
  case list.reverse(whole_lines(printed)) {
    [id, ..notes] ->
      list.reverse([
        "started process "
          <> id
          <> ": it runs on until you stop it or the sandbox stops; see its output with the process tool",
        ..notes
      ])
      |> string.join("\n")
    [] -> "the process gave no number: list the processes"
  }
}

fn listed(printed: String) -> String {
  case printed {
    "" -> "no processes"
    _ -> printed
  }
}

fn bash(output: Output, seconds: Int, limit: Int) -> String {
  let printed = text.both_ends(output.text, limit - notes)
  let printed = case printed == "" || string.ends_with(printed, "\n") {
    True -> printed
    False -> printed <> "\n"
  }
  let cut = case output.extent {
    ports.Cut ->
      "[the output was too long and its end is missing: send it to a file]\n"
    ports.Whole -> ""
  }
  let end = case output.ending {
    ports.TimedOut -> "[stopped after " <> int.to_string(seconds) <> " seconds]"
    ports.Exited -> "[exit code " <> int.to_string(output.exit_code) <> "]"
  }
  printed <> cut <> end
}

/// `printed` has one line more than asked if the file goes on, or more bytes
/// than the limit if they end inside a line.
fn read(
  printed: String,
  offset: Int,
  count: Int,
  limit: Int,
) -> Result(String, Problem) {
  let all = whole_lines(printed)
  let complete = case
    string.code_unit_size(printed) > limit,
    list.reverse(all)
  {
    True, [_, first, ..rest] -> list.reverse([first, ..rest])
    _, _ -> all
  }
  let numbered =
    list.take(complete, count)
    |> list.index_map(fn(line, index) {
      int.to_string(offset + index) <> "|" <> line
    })
  let #(shown, _) = text.first_lines(numbered, limit - notes)
  let next = offset + list.length(shown)
  case shown, numbered {
    [], [] if offset == 1 -> Ok("[the file is empty]")
    [], [] -> Error(EndsBefore(offset:))
    [], [first, ..] ->
      Ok(
        text.start(first, limit - notes)
        <> "\n[line "
        <> int.to_string(offset)
        <> " is cut: use bash for the rest; continue with offset "
        <> int.to_string(offset + 1)
        <> "]",
      )
    _, _ ->
      case list.length(shown) < list.length(all) {
        True ->
          Ok(
            string.join(shown, "\n")
            <> "\n[more lines: continue with offset "
            <> int.to_string(next)
            <> "]",
          )
        False -> Ok(string.join(shown, "\n"))
      }
  }
}

fn search(output: Output, count: Int, limit: Int) -> String {
  let found = whole_lines(output.text)
  let #(shown, fit) = text.first_lines(list.take(found, count), limit - notes)
  let shown_text = string.join(shown, "\n")
  let complete =
    fit == text.AllFit
    && output.extent == ports.Whole
    && list.length(found) <= count
  case complete {
    True -> shown_text
    False -> shown_text <> "\n[more matches: narrow the pattern or the path]"
  }
}

fn edited(path: String, printed: String) -> Result(String, Problem) {
  case int.parse(string.trim(printed)) {
    Ok(lines) ->
      Ok("edited " <> path <> " at line " <> int.to_string(lines + 1))
    Error(Nil) -> Error(NoEditAnswer(printed:))
  }
}

fn whole_lines(printed: String) -> List(String) {
  case printed, string.ends_with(printed, "\n") {
    "", _ -> []
    _, True -> string.split(string.drop_end(printed, 1), "\n")
    _, False -> string.split(printed, "\n")
  }
}
