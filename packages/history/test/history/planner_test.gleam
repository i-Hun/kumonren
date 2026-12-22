import gleam/int
import gleam/list
import gleam/string
import history/domain.{
  type Event, Compacted, Recorded, Said, Summarized, ToolResult, User,
}
import history/planner.{Fits, Limits, Summarize, TooLarge}
import history/support.{numbered, reply}
import qcheck

fn steps(count: Int, bytes: Int) -> List(Event) {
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
  // A step has about 130 tokens, so a quarter of the limit keeps two of ten.
  let events = numbered(steps(10, 300))
  let assert Summarize(through:, source:, summary_tokens:) =
    planner.plan(events, Limits(1200, 1000))
  assert through == 17
  assert summary_tokens == 150
  // The task stays as it is, so it is not a part of the source.
  assert !list.contains(source, User("task"))
  // The request for the summary has to fit too: the rest waits for a round.
  let assert Summarize(through: first, ..) =
    planner.plan(events, Limits(800, 1000))
  assert first < 17
}

pub fn what_cannot_shrink_is_too_large_test() {
  assert planner.plan(
      numbered([Said(User(string.repeat("x", 3000)))]),
      Limits(500, 1000),
    )
    == TooLarge(tokens: 1008, limit: 500)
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
/// within the limit.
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
    Summarize(through:, source:, summary_tokens:) -> {
      assert source != []
      let source_tokens =
        list.fold(source, 0, fn(total, message) {
          total + planner.estimate(message)
        })
      assert source_tokens + summary_tokens <= limits.input_tokens
      let event = Compacted(Summarized(through, "short"))
      assert support.decision(events, event) == domain.Write
      let next = list.length(events) + 1
      rounds(list.append(events, [Recorded(next, event)]), limits, left - 1)
    }
  }
}
