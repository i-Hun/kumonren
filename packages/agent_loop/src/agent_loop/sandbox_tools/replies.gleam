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
import agent_loop/sandbox_tools/text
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
  OldTextNotFound(path: String)
  OldTextNotUnique(path: String)
  NoEditAnswer(printed: String)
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
    OldTextNotFound(path:) ->
      "old_text not found in "
      <> path
      <> ": it must match exactly, with spaces and line ends"
    OldTextNotUnique(path:) ->
      "old_text occurs more than once in "
      <> path
      <> ": add lines around it until it is unique"
    NoEditAnswer(printed:) ->
      "the edit gave no answer: read the file\n" <> printed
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
  case request, output.timed_out, output.exit_code {
    // A command stopped by its time limit is a failure, unlike any exit code.
    domain.Bash(..), True, _ ->
      Error(BashStopped(output:, seconds:, room: limit))
    domain.Bash(..), False, _ -> Ok(bash(output, seconds, limit))
    domain.Read(..), True, _
    | domain.Search(..), True, _
    | domain.Write(..), True, _
    | domain.Edit(..), True, _
    -> Error(Stopped(seconds:))
    domain.Read(offset:, limit: lines, ..), _, 0 ->
      read(output.text, offset, lines, limit)
    domain.Read(path:, ..), _, code if code == commands.not_text ->
      Error(NotText(path:))
    domain.Search(limit: matches, ..), _, 0
    | domain.Search(limit: matches, ..), _, 141
    -> Ok(search(output, matches, limit))
    domain.Search(..), _, 1 -> Ok("no matches")
    domain.Write(path:, content:), _, 0 ->
      Ok(
        "wrote "
        <> int.to_string(string.code_unit_size(content))
        <> " bytes to "
        <> path,
      )
    domain.Edit(path:, ..), _, 0 -> edited(path, output.text)
    domain.Edit(path:, ..), _, code if code == commands.not_found ->
      Error(OldTextNotFound(path:))
    domain.Edit(path:, ..), _, code if code == commands.not_unique ->
      Error(OldTextNotUnique(path:))
    domain.Read(path:, ..), _, code
    | domain.Edit(path:, ..), _, code
      if code == commands.no_file
    -> Error(NoFile(path:))
    domain.Read(..), _, code
    | domain.Search(..), _, code
    | domain.Write(..), _, code
    | domain.Edit(..), _, code
    -> Error(CommandFailed(printed: output.text, exit_code: code))
  }
}

fn bash(output: Output, seconds: Int, limit: Int) -> String {
  let printed = text.both_ends(output.text, limit - notes)
  let printed = case printed == "" || string.ends_with(printed, "\n") {
    True -> printed
    False -> printed <> "\n"
  }
  let cut = case output.cut {
    True ->
      "[the output was too long and its end is missing: send it to a file]\n"
    False -> ""
  }
  let end = case output.timed_out {
    True -> "[stopped after " <> int.to_string(seconds) <> " seconds]"
    False -> "[exit code " <> int.to_string(output.exit_code) <> "]"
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
  case fit && !output.cut && list.length(found) <= count {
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
