import gleam/list
import gleam/option.{None}
import gleam/string
import history/domain.{
  CallHeld, CallStarted, Compacted, ModelReply, Recorded, ResultRemoved,
  ResultRetold, ResultShortened, Said, Summarized, System, ToolCall, ToolResult,
  User,
}
import history/excerpt
import history/support
import history/working_copy
import qcheck

const no_limit = 1_000_000

fn copy(events: List(domain.Event), result_bytes: Int) -> List(domain.Message) {
  working_copy.messages(working_copy.project(
    support.numbered(events),
    result_bytes,
  ))
}

pub fn without_checkpoints_the_copy_is_the_history_test() -> Nil {
  let events = [
    Said(System("rules")),
    Said(User("task")),
    support.reply(["a"]),
    Said(ToolResult("a", "A", None)),
  ]
  assert list.map(copy(events, no_limit), Said) == events
}

pub fn a_summary_replaces_the_steps_before_it_test() -> Nil {
  let events = [
    Said(System("rules")),
    Said(User("task")),
    support.reply(["a"]),
    Said(ToolResult("a", "A", None)),
    support.reply(["a"]),
    Said(ToolResult("a", "B", None)),
    support.reply([]),
    Compacted(Summarized(4, "read A")),
  ]
  assert copy(events, no_limit)
    == [
      System("rules"),
      User("task"),
      User("Summary of the earlier work:\nread A"),
      ModelReply("reply", "", [ToolCall("a", "atlas.read", "{}")]),
      ToolResult("a", "B", None),
      ModelReply("reply", "", []),
    ]
}

fn result_after(edits: List(domain.Checkpoint), content: String) -> String {
  let events = [
    Said(User("task")),
    support.reply(["a"]),
    Said(ToolResult("a", content, None)),
    ..list.map(edits, Compacted)
  ]
  let assert Ok(ToolResult("a", content, None)) = list.last(copy(events, 1000))
  content
}

pub fn a_large_result_is_shortened_test() -> Nil {
  let content = "first" <> string.repeat("x", 5000) <> "last"
  let short = result_after([], content)
  assert string.starts_with(short, "first")
  assert string.ends_with(short, "last")
  assert string.contains(
    short,
    "[tool result 3: 4009 bytes left out here; the hub keeps the full text]",
  )
  assert excerpt.size(short) < 1100
  assert result_after([], string.repeat("x", 1000)) == string.repeat("x", 1000)
}

/// The hub keeps the answer of a server whole, to read in parts. A request shows
/// no more of it than when the hub cut it, also where the model takes more.
pub fn an_answer_of_a_server_is_no_longer_in_a_request_test() -> Nil {
  let long = string.repeat("x", 100_000)
  let events = fn(tool) {
    [
      Said(User("task")),
      Said(ModelReply("reply", "", [ToolCall("a", tool, "{}")])),
      Said(ToolResult("a", long, None)),
    ]
  }
  let size = fn(tool) {
    let assert Ok(ToolResult("a", content, None)) =
      list.last(copy(events(tool), no_limit))
    excerpt.size(content)
  }
  // The hub cut at 20,000 bytes and said so.
  assert size("call_tool") <= 20_000
  assert size("read") == 100_000
}

pub fn the_model_edits_one_result_test() -> Nil {
  let content = string.repeat("x", 900)
  let removed = "[tool result 3: removed; the hub keeps the full text]"
  assert result_after([ResultRemoved(3)], content) == removed
  assert result_after([ResultRetold(3, "all x")], content)
    == "[tool result 3: retold; the hub keeps the full text]\nall x"
  let short = result_after([ResultShortened(3, 30)], content)
  assert string.starts_with(short, string.repeat("x", 20) <> "\n[tool result 3")
  // The latest edit wins.
  assert result_after([ResultRetold(3, "all x"), ResultRemoved(3)], content)
    == removed
}

pub fn an_edit_never_makes_a_result_longer_test() -> Nil {
  assert result_after([ResultRemoved(3)], "ok") == "ok"
  assert result_after([ResultShortened(3, 1)], "ok!") == "ok!"
  assert result_after([ResultRetold(3, "ok")], "ok") == "ok"
}

/// Whatever the edits and the shortening, a result in the copy is never
/// longer than the one stored in the history.
pub fn a_result_in_the_copy_is_never_longer_than_stored_test() -> Nil {
  use #(events, result_bytes) <- qcheck.given(qcheck.tuple2(
    support.histories(),
    qcheck.bounded_int(1, 500),
  ))
  let copy = working_copy.project(events, result_bytes)
  list.each(list.append(copy.opening, copy.rest), fn(line) {
    case line.message {
      ToolResult(_, content, _) -> {
        case
          list.find(events, fn(recorded) { recorded.sequence == line.sequence })
        {
          Ok(Recorded(event: Said(ToolResult(_, original, _)), ..)) -> {
            assert excerpt.size(content) <= excerpt.size(original)
          }
          Ok(Recorded(event: Said(System(_)), ..))
          | Ok(Recorded(event: Said(User(_)), ..))
          | Ok(Recorded(event: Said(ModelReply(..)), ..))
          | Ok(Recorded(event: Compacted(_), ..))
          | Ok(Recorded(event: CallStarted(_), ..))
          | Ok(Recorded(event: CallHeld(_), ..))
          | Error(Nil) -> Nil
        }
      }
      System(_) | User(_) | ModelReply(..) -> Nil
    }
  })
}

pub fn an_excerpt_never_splits_a_character_test() -> Nil {
  use #(text, bytes) <- qcheck.given(qcheck.tuple2(
    support.text(),
    qcheck.bounded_int(0, 2000),
  ))
  let head = excerpt.head(text, bytes)
  assert string.starts_with(text, head)
  assert excerpt.size(head) <= bytes
  assert head == text || excerpt.size(head) > bytes - 4
  let tail = excerpt.tail(text, bytes)
  assert string.ends_with(text, tail)
  assert excerpt.size(tail) <= bytes
  assert tail == text || excerpt.size(tail) > bytes - 4
}

/// The main property: whatever happened, every result in the copy follows its
/// call, and a call without a result is still there.
pub fn a_call_and_its_result_stay_together_test() -> Nil {
  use #(events, result_bytes) <- qcheck.given(qcheck.tuple2(
    support.histories(),
    qcheck.bounded_int(1, 500),
  ))
  let messages =
    working_copy.messages(working_copy.project(events, result_bytes))
  let open =
    list.fold(messages, [], fn(open, message) {
      case message {
        ToolResult(call_id:, ..) -> {
          assert list.contains(open, call_id)
          list.filter(open, fn(id) { id != call_id })
        }
        ModelReply(tool_calls:, ..) -> {
          assert open == []
          list.map(tool_calls, fn(call) { call.id })
        }
        System(_) | User(_) -> {
          assert open == []
          []
        }
      }
    })
  assert open == domain.open_calls(events)
  let assert Ok(User("task")) = list.first(messages)
  Nil
}

pub fn the_model_does_not_see_the_marks_of_calls_test() -> Nil {
  let said = [
    Said(User("task")),
    support.reply(["a"]),
    Said(ToolResult("a", "A", None)),
  ]
  let marked = [
    Said(User("task")),
    support.reply(["a"]),
    CallStarted("a"),
    CallHeld("a"),
    CallStarted("a"),
    Said(ToolResult("a", "A", None)),
  ]
  assert copy(marked, no_limit) == copy(said, no_limit)
}
