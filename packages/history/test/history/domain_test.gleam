import gleam/list
import gleam/option.{None, Some}
import gleam/string
import history/domain.{
  CallHeld, CallStarted, Compacted, Recorded, Refuse, Replay, ResultRemoved,
  ResultShortened, Said, Summarized, System, ToolCall, ToolResult, User, Write,
}
import history/support.{decision, numbered, reply}

fn invalid(event: domain.Event) -> domain.Invalid {
  let assert Error(invalid) = domain.entry("turn", "key", event)
  invalid
}

pub fn an_event_is_checked_by_itself_test() {
  assert domain.entry("", "key", reply([])) == Error(domain.InvalidTurnId)
  assert domain.entry("a b", "key", reply([])) == Error(domain.InvalidTurnId)
  assert domain.entry("turn", "", reply([])) == Error(domain.InvalidRequestKey)
  assert invalid(reply(["a", "a"])) == domain.InvalidToolCall
  assert invalid(reply([""])) == domain.InvalidToolCall
  assert invalid(Said(domain.ModelReply("", "", [ToolCall("a", "", "")])))
    == domain.InvalidToolCall
  assert invalid(Compacted(Summarized(1, " \n"))) == domain.EmptySummary
  assert invalid(Compacted(ResultShortened(1, 0))) == domain.InvalidNumber
  let limit = domain.event_byte_limit
  let assert Ok(_) =
    domain.entry("turn", "key", Said(User(string.repeat("a", limit))))
  assert invalid(Said(User(string.repeat("a", limit + 1))))
    == domain.EventTooLarge(limit)
}

pub fn a_request_key_belongs_to_one_event_test() {
  let assert Ok(entry) = domain.entry("turn", "key", Said(User("one")))
  assert domain.decide(entry, Some(Recorded(4, Said(User("one")))), [])
    == Replay(4)
  assert domain.decide(entry, Some(Recorded(4, Said(User("two")))), [])
    == Refuse(domain.RequestKeyReused)
  // The same text in another role is another event.
  assert domain.decide(entry, Some(Recorded(4, Said(System("one")))), [])
    == Refuse(domain.RequestKeyReused)
}

pub fn results_answer_the_open_calls_only_test() {
  let events = numbered([Said(User("task")), reply(["a", "b"])])
  assert decision(events, Said(ToolResult("b", "", None))) == Write
  assert decision(events, Said(ToolResult("x", "", None)))
    == Refuse(domain.UnknownCall)
  assert decision(events, Said(User("hurry"))) == Refuse(domain.CallsOpen)
  assert decision(events, reply([])) == Refuse(domain.CallsOpen)
  let events = support.add(events, Said(ToolResult("b", "", None)))
  assert decision(events, Said(ToolResult("b", "", None)))
    == Refuse(domain.UnknownCall)
  assert domain.open_calls(events) == ["a"]
  let events = support.add(events, Said(ToolResult("a", "", None)))
  assert decision(events, reply([])) == Write
}

/// 1 task, 2 reply, 3 and 4 results, 5 reply, 6 result, 7 reply.
fn long_history() -> List(domain.Recorded) {
  numbered([
    Said(User("task")),
    reply(["a", "b"]),
    Said(ToolResult("a", "A", None)),
    Said(ToolResult("b", "B", None)),
    reply(["a"]),
    Said(ToolResult("a", "C", None)),
    reply(["a"]),
  ])
}

pub fn a_summary_ends_after_a_complete_step_test() {
  let events = long_history()
  assert domain.safe_cuts(events) == [4, 6]
  let refused =
    list.filter([0, 1, 2, 3, 4, 5, 6, 7, 8], fn(through) {
      decision(events, Compacted(Summarized(through, "s")))
      == Refuse(domain.UnsafeCut)
    })
  assert refused == [0, 1, 2, 3, 5, 7, 8]
  let events = support.add(events, Compacted(Summarized(4, "s")))
  assert domain.safe_cuts(events) == [6]
}

pub fn the_step_that_the_model_has_not_seen_is_not_summarised_test() {
  let events = list.take(long_history(), 6)
  assert domain.safe_cuts(events) == [4]
}

pub fn only_a_visible_result_is_edited_test() {
  let events = long_history()
  assert decision(events, Compacted(ResultRemoved(3))) == Write
  assert decision(events, Compacted(ResultRemoved(2)))
    == Refuse(domain.UnknownResult)
  assert decision(events, Compacted(ResultRemoved(9)))
    == Refuse(domain.UnknownResult)
  let events = support.add(events, Compacted(Summarized(4, "s")))
  assert decision(events, Compacted(ResultRemoved(3)))
    == Refuse(domain.UnknownResult)
  assert decision(events, Compacted(ResultRemoved(6))) == Write
}

pub fn a_call_starts_once_until_it_is_held_test() {
  let events = numbered([Said(User("task")), reply(["a", "b"])])
  assert decision(events, CallStarted("x")) == Refuse(domain.UnknownCall)
  assert decision(events, CallHeld("a")) == Refuse(domain.CallNotStarted)
  let events = support.add(events, CallStarted("a"))
  assert decision(events, CallStarted("a")) == Refuse(domain.CallStartedBefore)
  assert decision(events, CallStarted("b")) == Write
  // A mark is no result: the call stays open.
  assert domain.open_calls(events) == ["a", "b"]
  let held = support.add(events, CallHeld("a"))
  assert decision(held, CallHeld("a")) == Refuse(domain.CallNotStarted)
  assert decision(held, CallStarted("a")) == Write
  let done = support.add(events, Said(ToolResult("a", "A", None)))
  assert decision(done, CallStarted("a")) == Refuse(domain.UnknownCall)
  assert decision(done, CallHeld("a")) == Refuse(domain.UnknownCall)
  assert invalid(CallStarted("")) == domain.InvalidToolCall
}

/// An id may come again in a later reply: that is another call.
pub fn a_new_reply_forgets_the_started_calls_test() {
  let events =
    numbered([
      Said(User("task")),
      reply(["a"]),
      CallStarted("a"),
      Said(ToolResult("a", "A", None)),
      reply(["a"]),
    ])
  assert decision(events, CallStarted("a")) == Write
  assert domain.safe_cuts(events) == [4]
}
