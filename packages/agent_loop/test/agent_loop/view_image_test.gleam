//// `view_image` with a scripted sandbox: what it asks for and what it makes of
//// the answers. The scripts themselves run in `view_image_shell_test`.

import agent_loop/ports.{ToolCall}
import agent_loop/sandbox_tools/files
import agent_loop/sandbox_tools/ports as sandbox
import agent_loop/sandbox_tools/view_image
import agent_loop/tools.{type ToolReport, Errored, Showed}
import gleam/bit_array
import gleam/crypto
import gleam/erlang/process
import gleam/int
import gleam/json
import gleam/list
import gleam/string

fn digest(content: BitArray) -> String {
  crypto.hash(crypto.Sha256, content)
  |> bit_array.base16_encode
  |> string.lowercase
}

fn printed(text: String) -> Result(sandbox.Output, sandbox.Failure) {
  Ok(sandbox.Output(
    text:,
    exit_code: 0,
    ending: sandbox.Exited,
    extent: sandbox.Whole,
  ))
}

fn measured(content: BitArray) -> Result(sandbox.Output, sandbox.Failure) {
  printed(
    int.to_string(bit_array.byte_size(content))
    <> "\n"
    <> digest(content)
    <> "  -\n",
  )
}

/// Answers the commands in this order. Gives the report, the bytes that went to
/// the hub and how many answers were left.
fn view(
  answers: List(Result(sandbox.Output, sandbox.Failure)),
  arguments: String,
) -> #(ToolReport, List(BitArray), Int) {
  let waiting = process.new_subject()
  list.each(answers, process.send(waiting, _))
  let kept = process.new_subject()
  let report =
    view_image.run(
      sandbox.Sandbox(run: fn(_, _) {
        let assert Ok(answer) = process.receive(waiting, within: 0)
        answer
      }),
      fn(content) {
        process.send(kept, content)
        Ok(#("image/png", string.repeat("ab", 32)))
      },
      fn(refusal) { refusal },
      ToolCall("c", "view_image", arguments),
    )
  #(report, received(kept), list.length(received(waiting)))
}

fn received(subject: process.Subject(a)) -> List(a) {
  case process.receive(subject, within: 0) {
    Ok(item) -> [item, ..received(subject)]
    Error(Nil) -> []
  }
}

fn path(name: String) -> String {
  json.to_string(json.object([#("path", json.string(name))]))
}

pub fn a_large_file_comes_in_parts_test() -> Nil {
  let first = <<1:size({ files.read_bytes * 8 })>>
  let content = <<first:bits, "the end":utf8>>
  let #(report, kept, left) =
    view(
      [
        measured(content),
        printed(bit_array.base64_encode(first, True)),
        printed(bit_array.base64_encode(<<"the end":utf8>>, True)),
      ],
      path("a.png"),
    )
  assert report
    == Showed(
      "c",
      "a.png: image/png, 147007 bytes, image abababababab",
      string.repeat("ab", 32),
    )
  assert kept == [content]
  assert left == 0
}

pub fn a_file_that_changes_is_not_shown_test() -> Nil {
  let content = <<"GIF89a":utf8, 1, 2, 3>>
  use other <- list.each([
    // Other bytes of the same length, and a file that got shorter.
    <<"GIF89a":utf8, 1, 2, 4>>,
    <<"GIF89a":utf8>>,
  ])
  let answers = [
    measured(content),
    printed(bit_array.base64_encode(other, True)),
  ]
  let assert #(Errored("c", message), [], 0) = view(answers, path("a.gif"))
  assert string.contains(message, "a.gif changed while it was read")
}

pub fn a_problem_of_the_sandbox_is_told_test() -> Nil {
  let failed = fn(text, exit_code, ending) {
    Ok(sandbox.Output(text:, exit_code:, ending:, extent: sandbox.Whole))
  }
  use #(answer, expected) <- list.each([
    #(failed("", 80, sandbox.Exited), "missing or not a regular file"),
    #(
      printed(
        "2000001
",
      ),
      "has 2000001 bytes, the limit is 2000000",
    ),
    #(
      failed("denied", 1, sandbox.Exited),
      "denied
[exit code 1]",
    ),
    #(failed("", 0, sandbox.TimedOut), "took too long"),
    #(printed("0\nabc"), "is empty"),
    #(printed("junk"), "no size of"),
    // The turn counts such a command as open.
    #(Error(sandbox.Unavailable), tools.sandbox_unavailable_text),
    #(Error(sandbox.NotRunning), "the sandbox is not running"),
  ])
  let assert #(Errored("c", message), [], 0) = view([answer], path("a.png"))
  assert string.contains(message, expected)
}

pub fn a_damaged_part_is_told_test() -> Nil {
  let answers = [measured(<<"GIF89a":utf8>>), printed("not base64!")]
  let assert #(Errored("c", message), [], 0) = view(answers, path("a.gif"))
  assert string.contains(message, "damaged")
}

pub fn wrong_arguments_run_nothing_test() -> Nil {
  use arguments <- list.each([
    "{}",
    path(""),
    path("a\u{0000}b"),
    "{\"path\":1}",
    "not json",
  ])
  let assert #(Errored("c", _), [], 0) = view([], arguments)
}

pub fn a_path_too_long_for_a_command_runs_nothing_test() -> Nil {
  let assert #(Errored("c", message), [], 0) =
    view([], path(string.repeat("a", 100_001)))
  assert string.contains(message, "too long")
}

pub fn a_refusal_of_the_hub_names_the_file_test() -> Nil {
  let answers = process.new_subject()
  process.send(answers, measured(<<"text":utf8>>))
  process.send(answers, printed(bit_array.base64_encode(<<"text":utf8>>, True)))
  assert view_image.run(
      sandbox.Sandbox(run: fn(_, _) {
        let assert Ok(answer) = process.receive(answers, within: 0)
        answer
      }),
      fn(_) { Error(" is not an image") },
      fn(refusal) { refusal },
      ToolCall("c", "view_image", path("a.txt")),
    )
    == Errored("c", "a.txt is not an image")
}
