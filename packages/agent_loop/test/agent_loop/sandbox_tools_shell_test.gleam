//// The base tools on a real shell, through the script of the sandbox image.
//// Needs bash, coreutils, diffutils, grep and perl, as the image has them.

import agent_loop/ports.{ToolCall}
import agent_loop/sandbox_tools/handler
import agent_loop/sandbox_tools/ports as sandbox
import agent_loop/tools.{type ToolReport, Errored, Returned}
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/string
import shellout

const hostile = [
  "plain.txt", "two words.txt", "it's \"quoted\".txt", "$(touch pwned).txt",
  "`touch pwned`.txt", "; touch pwned #.txt", "-n", "--help", "-",
  "'\u{0301};touch pwned;'\u{0301}", "'\u{200D};touch pwned;'\u{200D}",
  "-\u{0301}", "a\\b*?[x].txt", "new\nline.txt", "папка/файл.txt", "-dir/-file",
]

/// Runs the test in a new directory and removes it.
fn in_directory(test_body: fn(String) -> a) -> Nil {
  let assert Ok(path) =
    shellout.command(run: "mktemp", with: ["-d"], in: ".", opt: [])
  let directory = string.trim(path)
  let _ = test_body(directory)
  let assert Ok(_) =
    shellout.command(run: "rm", with: ["-rf", directory], in: ".", opt: [])
  Nil
}

fn use_tool(
  directory: String,
  name: String,
  arguments: List(#(String, Json)),
) -> ToolReport {
  handler.run(
    sandbox.Sandbox(run: fn(command, seconds) {
      Ok(shell(directory, command, seconds))
    }),
    ToolCall("c", name, json.to_string(json.object(arguments))),
  )
}

/// The same script and the same reading of its last line as in the sandbox.
fn shell(directory: String, command: String, seconds: Int) -> sandbox.Output {
  let assert Ok(here) = shellout.command(run: "pwd", with: [], in: ".", opt: [])
  let script = string.trim(here) <> "/../../deploy/sandbox/run-command.sh"
  let assert Ok(printed) =
    shellout.command(
      run: "bash",
      with: [script, int.to_string(seconds), "200000", command],
      in: directory,
      opt: [],
    )
  let assert [last, ..lines] = string.split(printed, "\n") |> list.reverse
  let assert Ok([exit_code, timed_out, cut]) =
    string.split(last, " ") |> list.try_map(int.parse)
  sandbox.Output(
    text: lines |> list.reverse |> string.join("\n"),
    exit_code:,
    timed_out: timed_out == 1,
    cut: cut == 1,
  )
}

fn bash(directory: String, command: String) -> String {
  let assert Returned(_, content) =
    use_tool(directory, "bash", [#("command", json.string(command))])
  content
}

fn write(directory: String, path: String, content: String) -> ToolReport {
  use_tool(directory, "write", [
    #("path", json.string(path)),
    #("content", json.string(content)),
  ])
}

fn read(directory: String, path: String) -> ToolReport {
  use_tool(directory, "read", [#("path", json.string(path))])
}

fn read_part(directory: String, path: String, offset: Int, limit: Int) {
  use_tool(directory, "read", [
    #("path", json.string(path)),
    #("offset", json.int(offset)),
    #("limit", json.int(limit)),
  ])
}

fn edit(directory: String, path: String, old: String, new: String) {
  use_tool(directory, "edit", [
    #("path", json.string(path)),
    #("old_text", json.string(old)),
    #("new_text", json.string(new)),
  ])
}

fn search(directory: String, arguments: List(#(String, Json))) -> ToolReport {
  use_tool(directory, "search", arguments)
}

pub fn hostile_names_are_only_names_test() {
  use directory <- in_directory
  list.each(hostile, fn(path) {
    let assert Returned(_, _) = write(directory, path, "one\ntwo\n")
    let assert Returned(_, _) = edit(directory, path, "two", "2")
    assert read(directory, path) == Returned("c", "1|one\n2|2")
    let assert Returned(_, found) =
      search(directory, [
        #("pattern", json.string("^one$")),
        #("path", json.string(path)),
      ])
    assert string.ends_with(found, ":1:one")
  })
  assert bash(directory, "ls | grep -cx pwned") == "0\n[exit code 1]"
}

pub fn hostile_text_is_only_text_test() {
  use directory <- in_directory
  let old =
    "'\"$(touch pwned)`touch pwned`\\n%s\n--x '\u{0301};touch pwned;'\u{200D}"
  let new = "&\\1 '$HOME' \\\\ %d\n\n"
  let assert Returned(_, _) = write(directory, "f", "a " <> old <> " z")
  let assert Returned(_, _) = edit(directory, "f", old, new)
  assert bash(directory, "cat f") == "a " <> new <> " z\n[exit code 0]"
  let assert Returned(_, "no matches") =
    search(directory, [
      #("pattern", json.string("--files$(touch pwned)")),
      #("glob", json.string("$(touch pwned)")),
    ])
  assert bash(directory, "ls") == "f\n[exit code 0]"
}

pub fn read_shows_a_part_and_where_to_continue_test() {
  use directory <- in_directory
  let _ = bash(directory, "seq 1 10 > n; : > empty")
  assert read_part(directory, "n", 3, 2)
    == Returned("c", "3|3\n4|4\n[more lines: continue with offset 5]")
  assert read_part(directory, "n", 9, 2) == Returned("c", "9|9\n10|10")
  assert read(directory, "empty") == Returned("c", "[the file is empty]")
  let assert Errored(_, message) = read_part(directory, "n", 11, 2)
  assert string.contains(message, "offset 11")
}

pub fn read_stops_at_whole_lines_within_its_limit_test() {
  use directory <- in_directory
  let _ = bash(directory, "yes 'яяяяяяяяя' | head -n 5000 > big")
  let assert Returned(_, content) = read(directory, "big")
  assert string.code_unit_size(content) <= handler.report_limit
  let assert [note, last, ..] = string.split(content, "\n") |> list.reverse
  let assert Ok(#(number, "яяяяяяяяя")) = string.split_once(last, "|")
  let assert Ok(number) = int.parse(number)
  assert note
    == "[more lines: continue with offset " <> int.to_string(number + 1) <> "]"
}

pub fn read_shows_the_start_of_a_line_that_is_too_long_test() {
  use directory <- in_directory
  let _ =
    bash(
      directory,
      "head -c 90000 /dev/zero | tr '\\0' x > l; echo >> l; echo b >> l",
    )
  let assert Returned(_, content) = read(directory, "l")
  assert string.code_unit_size(content) <= handler.report_limit
  assert string.starts_with(content, "1|xxx")
  assert string.contains(content, "line 1 is cut")
  assert string.ends_with(content, "continue with offset 2]")
}

pub fn read_refuses_what_is_not_a_text_file_test() {
  use directory <- in_directory
  let _ =
    bash(directory, "mkdir d; mkfifo p; printf 'a\\0b' > z; printf '\\xff' > b")
  list.each(["missing", "d", "p", "z", "b"], fn(path) {
    let assert Errored(_, _) = read(directory, path)
  })
}

pub fn edit_needs_exactly_one_match_test() {
  use directory <- in_directory
  let _ = write(directory, "f", "a.c abc\na.c\n")
  let assert Errored(_, twice) = edit(directory, "f", "a.c", "x")
  assert string.contains(twice, "more than once")
  let assert Errored(_, missing) = edit(directory, "f", "b.c", "x")
  assert string.contains(missing, "not found")
  let assert Errored(_, _) = edit(directory, "none", "a", "b")
  let _ = write(directory, "o", "aaa")
  let assert Errored(_, _) = edit(directory, "o", "aa", "b")
  assert bash(directory, "cat f") == "a.c abc\na.c\n[exit code 0]"
  assert edit(directory, "f", "c\na.c\n", "")
    == Returned("c", "edited f at line 1")
  assert bash(directory, "cat f") == "a.c ab\n[exit code 0]"
}

pub fn edit_keeps_every_other_byte_and_the_mode_test() {
  use directory <- in_directory
  let _ =
    bash(
      directory,
      "printf '\\xef\\xbb\\xbfa\\r\\n\\xff\\0old\\n\\n' > f; chmod 750 f",
    )
  assert edit(directory, "f", "old", "new")
    == Returned("c", "edited f at line 2")
  assert bash(
      directory,
      "printf '\\xef\\xbb\\xbfa\\r\\n\\xff\\0new\\n\\n' | cmp - f && stat -c %a f",
    )
    == "750\n[exit code 0]"
}

pub fn write_creates_directories_and_replaces_test() {
  use directory <- in_directory
  assert write(directory, "a/b/f", "яблоко\n\n")
    == Returned("c", "wrote 14 bytes to a/b/f")
  let assert Returned(_, _) = write(directory, "a/b/f", "")
  assert bash(directory, "stat -c %s a/b/f") == "0\n[exit code 0]"
  let assert Errored(_, _) = write(directory, "a/b", "x")
}

pub fn search_is_a_bounded_regular_expression_test() {
  use directory <- in_directory
  let _ = bash(directory, "seq 1 30 > n.txt; echo 1A > m.md; echo Я1 > r")
  assert search(directory, [
      #("pattern", json.string("^1\\d$")),
      #("path", json.string("n.txt")),
      #("limit", json.int(2)),
    ])
    == Returned(
      "c",
      "n.txt:10:10\nn.txt:11:11\n[more matches: narrow the pattern or the path]",
    )
  assert search(directory, [
      #("pattern", json.string("^1.$")),
      #("glob", json.string("*.md")),
    ])
    == Returned("c", "./m.md:1:1A")
  assert search(directory, [
      #("pattern", json.string("^я.$")),
      #("ignore_case", json.bool(True)),
    ])
    == Returned("c", "./r:1:Я1")
  assert search(directory, [#("pattern", json.string("^40$"))])
    == Returned("c", "no matches")
  let assert Errored(_, _) = search(directory, [#("pattern", json.string("("))])
  let assert Errored(_, _) =
    search(directory, [
      #("pattern", json.string("a")),
      #("path", json.string("missing")),
    ])
}
