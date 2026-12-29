//// The working copy before a model request, against scripted ports.

import agent_loop/ports.{Assistant, Denied, ToolResult, Unavailable, User}
import agent_loop/prepare_request/handler.{Ready, Summarize}
import agent_loop/run_turn_support as support
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/option.{None}
import gleam/string

pub type Seen {
  Asked(through: Int, messages: List(ports.Message))
  Recorded(through: Int, summary: String)
}

const source = [Assistant("I read", "", []), ToolResult("a", "A", None)]

/// Gives the plans one after another and repeats the last one.
fn run(
  plans: List(Result(handler.Prepared(List(ports.Message)), ports.PortError)),
  summary: Result(String, ports.PortError),
  stored: Result(Nil, ports.PortError),
) -> #(Result(List(ports.Message), ports.PortError), List(Seen)) {
  let seen = process.new_subject()
  let left = support.cell(plans)
  let result =
    handler.handle(
      handler.Ports(
        prepare: fn() {
          let assert [plan, ..rest] = left.get()
          case rest {
            [] -> Nil
            _ -> left.set(rest)
          }
          plan
        },
        summarize: fn(through, messages) {
          process.send(seen, Asked(through, messages))
          summary
        },
        record: fn(through, summary) {
          process.send(seen, Recorded(through, summary))
          stored
        },
      ),
    )
  #(result, support.drain(seen))
}

fn long(
  through: Int,
) -> Result(handler.Prepared(List(ports.Message)), ports.PortError) {
  Ok(Summarize(through:, source:, tokens: 25, bytes: 100))
}

pub fn a_ready_copy_costs_nothing_test() -> Nil {
  assert run([Ok(Ready([User("task")]))], Error(Unavailable), Ok(Nil))
    == #(Ok([User("task")]), [])
}

pub fn a_long_copy_is_summarised_recorded_and_prepared_again_test() -> Nil {
  let ready = Ok(Ready([User("task"), User("short")]))
  let #(result, seen) = run([long(4), long(9), ready], Ok("short"), Ok(Nil))
  assert result == Ok([User("task"), User("short")])
  let assert [
    Asked(4, messages),
    Recorded(4, "short"),
    Asked(9, _),
    Recorded(9, "short"),
  ] = seen
  // The work first, then the request to retell it.
  let assert [
    Assistant("I read", "", []),
    ToolResult("a", "A", None),
    User(instruction),
  ] = messages
  assert string.contains(instruction, "25 tokens")
}

/// The planner keeps at most 256 tokens for it, a byte each, with the JSON
/// around it and the room for the template.
pub fn the_instruction_fits_its_reserve_test() -> Nil {
  let assert User(text) = handler.instruction(125_000)
  assert string.length(json.to_string(json.string(text))) + 28 + 16 <= 256
}

pub fn a_summary_that_is_not_stored_sends_no_request_test() -> Nil {
  let #(result, seen) = run([long(4)], Ok("short"), Error(Denied("claim_lost")))
  assert result == Error(Denied("claim_lost"))
  assert list.length(seen) == 2
}

pub fn a_refused_summary_is_the_end_test() -> Nil {
  let refused = Error(Denied("budget_exhausted"))
  let #(result, seen) = run([long(4)], refused, Ok(Nil))
  assert result == Error(Denied("budget_exhausted"))
  let assert [Asked(4, _)] = seen
  Nil
}

pub fn a_copy_over_the_limit_sends_nothing_test() -> Nil {
  let refused = Error(Denied("context_too_large"))
  assert run([refused], Ok("short"), Ok(Nil))
    == #(Error(Denied("context_too_large")), [])
}

pub fn summaries_that_never_end_stop_test() -> Nil {
  let #(result, seen) = run([long(4)], Ok("short"), Ok(Nil))
  assert result == Error(Denied("context_too_large"))
  assert list.length(seen) == 2 * handler.round_limit
}

pub fn an_empty_summary_is_not_stored_test() -> Nil {
  let #(result, seen) = run([long(4)], Ok(" \n"), Ok(Nil))
  assert result == Error(Denied("empty_summary"))
  let assert [Asked(4, _)] = seen
  Nil
}

/// The room is counted in the JSON message: a newline takes two bytes there.
pub fn a_long_summary_is_cut_to_its_room_test() -> Nil {
  let stored = fn(summary) {
    let #(_, seen) = run([long(4)], Ok(summary), Error(Denied("stop")))
    let assert [_, Recorded(4, text)] = seen
    text
  }
  assert stored(string.repeat("x", 100)) == string.repeat("x", 100)
  assert stored(string.repeat("x", 101)) == string.repeat("x", 100)
  assert stored("x" <> string.repeat("\n", 60))
    == "x" <> string.repeat("\n", 49)
  assert stored(string.repeat("Ж", 60)) == string.repeat("Ж", 50)
}

pub fn a_dropped_summary_plans_again_without_it_test() -> Nil {
  let dropped = Error(Denied("summary_dropped"))
  let #(result, seen) =
    run([long(-4), Ok(Ready([User("task")]))], dropped, Ok(Nil))
  assert result == Ok([User("task")])
  let assert [Asked(-4, _)] = seen
  Nil
}
