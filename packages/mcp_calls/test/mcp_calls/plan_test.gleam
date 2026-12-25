//// What a list of calls says, and which plans can be carried out as a person
//// reads them.

import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import mcp_calls/plan.{Expect, Line, Take, Wait}
import mcp_calls/value.{NotSimple, NothingThere, Text, Truth, Whole}
import mcp_plans

fn line(rest: String) -> String {
  "{\"tool\":\"code/save\",\"arguments\":{\"text\":\"see LINK\"}" <> rest <> "}"
}

pub fn a_list_has_a_call_on_each_line_test() -> Nil {
  let first = "{\"tool\":\"crm/find\",\"arguments\":{\"b\":1,\"a\":\"x\\ny\"}}"
  let second = "{\"arguments\":{},\"tool\":\"crm/drop\"}"
  let assert Ok(lines) =
    mcp_plans.read_lines(first <> "\n\n" <> second <> "\r\n")
  assert list.map(lines, fn(line) { #(line.tool, line.arguments) })
    == [#("crm/find", "{\"a\":\"x\\ny\",\"b\":1}"), #("crm/drop", "{}")]
  assert !mcp_plans.is_plan(lines)
  let assert Error(unreadable) = mcp_plans.read_lines(first <> "\n \n" <> "{}")
  let why = mcp_plans.unreadable_line_to_string(unreadable)
  assert string.starts_with(why, "line 3 must be {\"tool\"")
  assert mcp_plans.read_lines("\n") == Ok([])
}

pub fn a_line_says_what_it_takes_and_expects_test() -> Nil {
  let text =
    line(
      ",\"with\":{\"LINK\":\"4/web_url\",\"ID\":\"2\"},\"expect\":{\"/ok\":true,\"/n\":3,\"\":\"done\"}",
    )
  let assert Ok([read] as lines) = mcp_plans.read_lines(text)
  assert read
    == Line(
      text:,
      tool: "code/save",
      arguments: "{\"text\":\"see LINK\"}",
      takes: [Take("ID", 2, ""), Take("LINK", 4, "/web_url")],
      expects: [
        Expect("", Text("done")),
        Expect("/n", Whole(3)),
        Expect("/ok", Truth(True)),
      ],
      wait: None,
    )
  assert mcp_plans.is_plan(lines)
  assert mcp_plans.show_line(read)
    == "code/save\n   text: see LINK\n   * ID is the answer to 2\n   * LINK is /web_url of the answer to 4\n   * goes on only if the answer is \"done\"\n   * goes on only if /n of the answer is 3\n   * goes on only if /ok of the answer is true"
}

const while = ",\"while\":{\"/status\":[\"running\",\"pending\"]},\"minutes\":30"

pub fn a_line_says_how_long_it_waits_test() -> Nil {
  let assert Ok([read] as lines) = mcp_plans.read_lines(line(while))
  assert read.wait
    == Some(Wait("/status", [Text("running"), Text("pending")], 30))
  assert mcp_plans.is_plan(lines)
  assert mcp_plans.show_line(read)
    == "code/save\n   text: see LINK\n   * looks again each minute, for up to 30 minutes, while /status of the answer is \"running\" or \"pending\""
}

/// A check with a typing error would be no check, and a place with a line break
/// would look like another line.
pub fn a_line_that_nobody_can_read_right_is_refused_test() -> Nil {
  use rest <- list.each([
    ",\"expects\":{\"/ok\":true}",
    ",\"expect\":{\"ok\":true}",
    ",\"expect\":{\"/ok\":null}",
    ",\"expect\":{\"/ok\\n5. mail/send {}\":true}",
    ",\"with\":{\"link\":\"1/a\"}",
    ",\"with\":{\"L\":\"1/a\"}",
    ",\"with\":{\"LINK\":\"/a\"}",
    ",\"with\":{\"LINK\":\"1/a\\nb\"}",
    ",\"with\":{\"LINK\":1}",
    ",\"while\":{\"/a\":[1]}",
    ",\"minutes\":5",
    ",\"while\":{\"/a\":[1]},\"minutes\":0",
    ",\"while\":{\"/a\":[1]},\"minutes\":-5",
    ",\"while\":{\"/a\":[]},\"minutes\":5",
    ",\"while\":{\"a\":[1]},\"minutes\":5",
    ",\"while\":{\"/a\":[1],\"/b\":[1]},\"minutes\":5",
  ])
  assert mcp_plans.read_lines(line(rest)) |> result.is_error
}

/// What the model reads.
type Told {
  Told(String)
}

fn checked(lines: List(#(String, String))) -> Result(Nil, Told) {
  let text =
    list.map(lines, fn(line) {
      "{\"tool\":\""
      <> line.0
      <> "\",\"arguments\":{\"a\":\"LINK\"}"
      <> line.1
      <> "}"
    })
    |> string.join("\n")
  let assert Ok(lines) = mcp_plans.read_lines(text)
  mcp_plans.check_plan(lines, asks: fn(tool) { tool != "read" }, minutes: 60)
  |> result.map_error(fn(problem) {
    Told(mcp_plans.plan_problem_to_string(problem))
  })
}

fn with(from: String) -> String {
  ",\"with\":{\"LINK\":\"" <> from <> "/a\"}"
}

pub fn a_value_comes_from_an_earlier_line_test() -> Nil {
  assert checked([#("save", ""), #("send", with("1"))]) == Ok(Nil)
  assert checked([#("save", ""), #("read", with("1"))]) == Ok(Nil)
  assert checked([#("read", ""), #("read", with("1"))]) == Ok(Nil)
  let problem = "line 2: LINK must come from an earlier line"
  use from <- list.each(["2", "3", "0", "-1"])
  assert checked([#("save", ""), #("send", with(from)), #("save", "")])
    == Error(Told(problem))
}

/// What anybody may write into a page chooses no receiver of a message.
pub fn a_call_that_asks_takes_nothing_from_one_that_reads_test() -> Nil {
  let assert Error(Told(why)) = checked([#("read", ""), #("send", with("1"))])
  assert string.starts_with(
    why,
    "line 2: LINK comes from a call that asks nobody",
  )
}

/// A yes would be over before the plan is, and nobody allows a call "for as often
/// as it takes".
pub fn a_plan_waits_within_its_yes_test() -> Nil {
  assert checked([#("read", while), #("save", "")]) == Ok(Nil)
  let assert Error(Told(why)) = checked([#("read", while), #("read", while)])
  assert string.starts_with(why, "the plan may wait for 60 minutes in all")
  let assert Error(Told(why)) = checked([#("save", while)])
  assert string.starts_with(why, "line 1: a call that a person allows")
}

pub fn a_mark_has_one_meaning_test() -> Nil {
  assert checked([#("save", ""), #("send", ",\"with\":{\"OTHER\":\"1/a\"}")])
    == Error(Told("line 2: OTHER does not stand in the arguments"))
  let assert Error(Told(why)) =
    checked([
      #("save", ""),
      #("send", ",\"with\":{\"LINK\":\"1/a\",\"LIN\":\"1/b\"}"),
    ])
  assert string.contains(why, "LIN is a part of another mark")
}

pub fn values_take_the_place_of_their_marks_test() -> Nil {
  let fill = fn(text, values) { plan.fill(text, values) }
  assert fill("{\"id\":\"ID\",\"text\":\"see LINK, LINK\"}", [
      #("ID", Whole(7)),
      #("LINK", Text("http://x/\"1\"")),
    ])
    == Ok("{\"id\":7,\"text\":\"see http://x/\\\"1\\\", http://x/\\\"1\\\"\"}")
  // A value that looks like a mark stays what it is.
  assert fill("{\"a\":[\"AA BB\"]}", [#("AA", Text("BB")), #("BB", Text("AA"))])
    == Ok("{\"a\":[\"BB AA\"]}")
  // The names of fields are nobody's to change, and a number has to be exact.
  assert fill("{\"ID\":\"x\"}", [#("ID", Text("y"))]) == Ok("{\"ID\":\"x\"}")
  assert fill("{\"id\":\"ID\"}", [#("ID", Whole(9_223_372_036_854_775_808))])
    |> result.is_error
}

pub fn a_value_is_found_at_its_place_test() -> Nil {
  let answer = "{\"a\":{\"b/c\":[{\"d\":1},\"two\"]},\"e\":null,\"0\":true}"
  assert value.at(answer, "/a/b~1c/0/d") == Ok(Whole(1))
  assert value.at(answer, "/a/b~1c/1") == Ok(Text("two"))
  assert value.at(answer, "/0") == Ok(Truth(True))
  assert value.at("KUM-1", "") == Ok(Text("KUM-1"))
  assert value.at("17", "") == Ok(Whole(17))
  assert value.at(answer, "/a") == Error(NotSimple)
  assert value.at(answer, "/e") == Error(NotSimple)
  use place <- list.each(["/a/b~1c/2", "/a/b~1c/-1", "/x/y"])
  assert value.at(answer, place) == Error(NothingThere)
}

/// Only something short on one line goes from an answer into a call.
pub fn a_long_value_is_left_out_test() -> Nil {
  let found = fn(text) { plan.found(text, [""]) }
  assert found("KUM-1") == [#("", Text("KUM-1"))]
  assert found(string.repeat("a", 200)) != []
  assert found(string.repeat("a", 201)) == []
  assert found("one\ntwo") == []
  assert found("") == []
}
