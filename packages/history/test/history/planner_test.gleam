import gleam/int
import gleam/list
import gleam/string
import history/domain.{
  Compacted, ModelReply, Recorded, Said, Summarized, ToolCall, ToolResult, User,
}
import history/planner.{Fits, Limits, Summarize, TooLarge}
import history/support.{numbered, reply}
import history/working_copy
import qcheck

fn steps(count: Int, bytes: Int) -> List(domain.Event) {
  int.range(from: 1, to: count + 1, with: [], run: fn(events, _) {
    [reply(["a"]), Said(ToolResult("a", string.repeat("x", bytes))), ..events]
  })
  |> list.prepend(Said(User("task")))
}

pub fn a_short_history_fits_test() {
  let assert Fits(messages:, tokens:) =
    planner.plan(numbered(steps(2, 100)), Limits(1000, 1000))
  assert list.length(messages) == 5
  assert tokens < 1000
}

pub fn the_oldest_steps_are_summarised_and_the_last_ones_kept_test() {
  // One step is 26 + 309 = 335 bytes of texts plus the room around two
  // messages, so of ten steps the summary request pays for two.
  let events = numbered(steps(10, 300))
  let assert Summarize(through:, source:, summary_tokens:, summary_bytes:) =
    planner.plan(events, Limits(1200, 1000))
  assert through == 7
  assert summary_bytes == 150
  assert summary_tokens == 37
  // The task stays as it is, so it is not a part of the source.
  assert !list.contains(source, User("task"))
  // The request for the summary has to fit too: the rest waits for a round.
  let assert Summarize(through: first, ..) =
    planner.plan(events, Limits(800, 1000))
  assert first < 17
}

pub fn a_summary_is_sized_under_the_event_limit_test() {
  let big = string.repeat("x", 900_000)
  let step = [reply(["a"]), Said(ToolResult("a", big))]
  let events =
    numbered(list.prepend(
      list.flatten(list.repeat(step, 20)),
      Said(User("task")),
    ))
  let assert Summarize(summary_bytes:, ..) =
    planner.plan(events, Limits(16_000_000, 1_000_000))
  assert summary_bytes == 500_000
  assert summary_bytes <= domain.event_byte_limit
}

pub fn what_cannot_shrink_is_too_large_test() {
  assert planner.plan(
      numbered([Said(User(string.repeat("x", 3000)))]),
      Limits(500, 1000),
    )
    == TooLarge(tokens: 3008, limit: 500)
  // The last step alone is over the limit, a summary of the first cannot help.
  let events = numbered(list.append(steps(1, 30), list.drop(steps(1, 3000), 1)))
  let assert TooLarge(limit: 500, ..) = planner.plan(events, Limits(500, 5000))
}

pub fn limits_without_room_are_refused_test() {
  assert planner.check(Limits(8, 1)) == Ok(Nil)
  assert planner.check(Limits(7, 1)) == Error(domain.InvalidNumber)
  assert planner.check(Limits(8, 0)) == Error(domain.InvalidNumber)
}

/// Every plan is accepted by the history, the rounds end, and what is sent is
/// within the limit. The summary text taken is the whole reserved size, the
/// worst case the caller may store.
pub fn planning_ends_within_the_limit_test() {
  use #(events, limit, result_bytes) <- qcheck.given(qcheck.tuple3(
    support.histories(),
    qcheck.bounded_int(8, 3000),
    qcheck.bounded_int(1, 1500),
  ))
  rounds(events, Limits(limit, result_bytes), 50)
}

fn rounds(
  events: List(domain.Recorded),
  limits: planner.Limits,
  left: Int,
) -> Nil {
  assert left > 0
  case planner.plan(events, limits) {
    Fits(messages:, tokens:) -> {
      assert tokens <= limits.input_tokens
      assert tokens
        == list.fold(messages, 0, fn(total, message) {
          total + planner.estimate(message)
        })
      Nil
    }
    TooLarge(tokens:, limit:) -> {
      assert tokens > limit
      Nil
    }
    Summarize(through:, source:, summary_tokens:, summary_bytes:) -> {
      assert source != []
      let source_tokens =
        list.fold(source, 0, fn(total, message) {
          total + planner.estimate(message)
        })
      assert source_tokens
        + planner.instruction_tokens(limits.input_tokens)
        + summary_tokens
        <= limits.input_tokens
      let event =
        Compacted(Summarized(through, string.repeat("x", summary_bytes)))
      assert support.decision(events, event) == domain.Write
      let next = list.length(events) + 1
      rounds(list.append(events, [Recorded(next, event)]), limits, left - 1)
    }
  }
}

/// A summary of the size the planner reserved is what the caller may store:
/// the reserve and the text agree. The copy never grows after a summary, and
/// when the kept part and the reserved room fit the limit, the next plan fits.
pub fn a_summary_never_spends_more_than_it_reserved_test() {
  use #(events, limit, result_bytes) <- qcheck.given(qcheck.tuple3(
    support.histories(),
    qcheck.bounded_int(8, 3000),
    qcheck.bounded_int(1, 1500),
  ))
  case planner.plan(events, Limits(limit, result_bytes)) {
    Summarize(through:, summary_bytes:, ..) -> {
      let before = copy_tokens(events, result_bytes)
      let next =
        list.append(events, [
          Recorded(
            list.length(events) + 1,
            Compacted(Summarized(through, string.repeat("x", summary_bytes))),
          ),
        ])
      let after = working_copy.project(next, result_bytes)
      assert copy_tokens(next, result_bytes) < before
      let kept =
        list.filter(after.rest, fn(line) { line.sequence > through })
        |> line_tokens
      let fixed =
        line_tokens(after.opening)
        + planner.estimate(User(working_copy.summary_prefix))
        + summary_bytes
      case fixed + kept <= limit {
        True -> {
          let assert Fits(tokens:, ..) =
            planner.plan(next, Limits(limit, result_bytes))
          assert tokens <= limit
        }
        False -> Nil
      }
    }
    Fits(..) | TooLarge(..) -> Nil
  }
}

fn copy_tokens(events: List(domain.Recorded), result_bytes: Int) -> Int {
  let copy = working_copy.project(events, result_bytes)
  line_tokens(copy.opening) + line_tokens(copy.rest)
}

fn line_tokens(lines: List(working_copy.Line)) -> Int {
  list.fold(lines, 0, fn(total, line) { total + planner.estimate(line.message) })
}

/// A token holds at least one byte: numbers, hex and base64 take more tokens
/// per byte than English, so every byte of the text is charged as a token.
pub fn the_estimate_charges_every_byte_test() {
  assert planner.estimate(User(string.repeat("7,", 400))) == 808
  assert planner.estimate(User("task")) == 12
  assert planner.estimate(ModelReply("", [ToolCall("c", "atlas.read", "{}")]))
    == 1 + 10 + 2 + 8
}
