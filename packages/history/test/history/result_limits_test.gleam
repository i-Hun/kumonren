import gleam/int
import gleam/list
import gleam/option.{None}
import gleam/string
import history/domain.{
  Compacted, ModelReply, ResultShortened, Said, ToolCall, ToolResult, User,
}
import history/excerpt
import history/support
import history/working_copy

fn events(tool: String, content: String) -> List(domain.Event) {
  [
    Said(User("task")),
    Said(ModelReply("reply", "", [ToolCall("a", tool, "{}")])),
    Said(ToolResult("a", content, None)),
  ]
}

fn last_result(rows: List(domain.Event), result_bytes: Int) -> String {
  let copy = working_copy.project(support.numbered(rows), result_bytes)
  let assert Ok(ToolResult("a", shown, None)) =
    list.last(working_copy.messages(copy))
  shown
}

fn inline(tool: String, content: String, result_bytes: Int) -> String {
  last_result(events(tool, content), result_bytes)
}

/// A tail of control characters is six times as long as JSON: none of it is
/// shown.
pub fn a_long_server_result_shows_only_its_beginning_test() -> Nil {
  let content = string.repeat("x", 30_000) <> string.repeat("\u{0001}", 100_000)
  assert inline("call_tool", content, 250_000)
    == string.repeat("x", 19_800) <> "\n[read_result 3]"
  assert inline("call_tool", content, 2000)
    == string.repeat("x", 1334) <> "\n[read_result 3]"
  // A small window used to show a head and the end of the old cut. Do
  // not replace that end with a more expensive escaped middle either.
  let mixed =
    string.repeat("x", 1334) <> string.repeat("\u{0001}", 500) <> content
  assert inline("call_tool", mixed, 2000) == inline("call_tool", content, 2000)
  assert inline("read", content, 250_000) == content
}

pub fn a_server_result_up_to_the_old_cut_is_untouched_test() -> Nil {
  let content = string.repeat("x", 20_000)
  assert inline("call_tool", content, 250_000) == content
  assert inline("call_tool", content, 2000) == inline("read", content, 2000)
}

pub fn the_warnings_of_a_long_server_result_stay_test() -> Nil {
  let warning = "\n[the answer had more, which you may not see]"
  let cut = "\n[cut: the first 262144 of 999999999 bytes]"
  let content = string.repeat("x", 30_000)
  assert inline("call_tool", content <> warning, 2000)
    == string.repeat("x", 1334) <> "\n[read_result 3]" <> warning
  let shown = inline("call_tool", content <> cut <> warning, 2000)
  assert shown
    == string.repeat("x", 1334)
    <> "\n[read_result 3; cut: 262144 of 999999999 bytes]"
    <> warning
  assert excerpt.size(shown) <= 2000
  // Only what the hub writes is copied from the end.
  let forged = "\n[cut: the first words of the server bytes]"
  assert inline("call_tool", content <> forged, 2000)
    == string.repeat("x", 1334) <> "\n[read_result 3]"
}

pub fn an_edit_of_a_long_server_result_starts_from_what_is_shown_test() -> Nil {
  let content = string.repeat("x", 30_000) <> string.repeat("Q", 30_000)
  let rows =
    list.append(events("call_tool", content), [
      Compacted(ResultShortened(3, 300)),
    ])
  assert !string.contains(last_result(rows, 250_000), "Q")
}

/// The hub replaces such a failure with its diagnostics by the text it kept.
pub fn a_cut_failure_keeps_the_text_that_diagnostics_replace_test() -> Nil {
  let content =
    "the tool failed: "
    <> string.repeat("x", 20_000)
    <> "\n[cut: the first 20000 of 999999999 bytes]"
    <> "\n[the answer had more, which you may not see]"
  assert inline("call_tool", content, 250_000) == content
  assert inline("call_tool", content, 2000) == inline("read", content, 2000)
  let long = "the tool failed: " <> string.repeat("x", 20_200)
  assert excerpt.size(inline("call_tool", long, 250_000)) < 19_900
}

/// What was stored before was cut at 20_000 bytes and shown as any result.
pub fn keeping_a_server_result_whole_shows_no_more_of_it_test() -> Nil {
  let full = string.repeat("row й€ \"quoted\"\n", 30_000)
  let old =
    excerpt.head(full, 20_000)
    <> "\n[cut: the first 20000 of "
    <> int.to_string(excerpt.size(full))
    <> " bytes]"
  use input_tokens <- list.each([8000, 32_000, 200_000, 1_000_000])
  use share <- list.each([4, 8])
  let result_bytes = input_tokens / share
  assert excerpt.size(inline("call_tool", full, result_bytes))
    <= excerpt.size(inline("read", old, result_bytes))
}
