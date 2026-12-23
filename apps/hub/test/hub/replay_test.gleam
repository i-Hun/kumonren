import agent_loop
import gleam/json
import gleam/list
import gleam/string
import history
import hub/replay
import hub/replay/run
import hub/replay_examples as examples
import sessions

import simplifile

pub fn synthetic_traces_match_test() {
  use example <- list.each([
    examples.Success,
    examples.ToolError,
    examples.Interrupted,
  ])
  let assert Ok(saved) = simplifile.read(examples.path(example))
  let actual = string.split(examples.trace(example), "\n")
  let expected = string.split(saved, "\n")
  let assert Ok(lines) = list.strict_zip(expected, actual)
  use #(step, pair) <- list.each(
    list.index_map(lines, fn(line, i) { #(i, line) }),
  )
  assert #(step, pair.0) == #(step, pair.1)
}

pub fn success_test() {
  let #(journal, replies) = examples.fixture(examples.Success)
  assert replay.check("test", journal, replies, examples.done)
    == Ok(run.Finished)
}

pub fn replay_delivers_corrections_only_at_their_recorded_boundary_test() {
  let #(journal, replies) = examples.fixture(examples.Success)
  let assert [opening, reply, marks, results, final] = journal
  let first = history.Said(history.User("keep"))
  let second = history.Said(history.User("both"))
  let users = [first, second]
  let correction = history.Batch(marks.replay, users)
  let before_model = [opening, correction, reply, marks, results, final]
  assert replay.check("test", before_model, replies, examples.done)
    == Ok(run.Finished)
  let after_tools = [opening, reply, marks, results, correction, final]
  assert replay.check("test", after_tools, replies, examples.done)
    == Ok(run.Finished)

  let skip = fn(id) {
    history.Said(history.ToolResult(id, "Skipped: the user sent a correction."))
  }
  let skipped = [skip("a"), skip("a_dup1"), ..users]
  let before_tools = fn(events) {
    let batch = history.Batch(marks.replay, events)
    replay.check("test", [opening, reply, batch, final], replies, examples.done)
  }
  assert before_tools(skipped) == Ok(run.Finished)
  // The loop must reproduce the skipped results, not take them on trust.
  let assert Error(_) = before_tools([skip("a_dup1"), skip("a"), ..users])
  let assert Error(_) = before_tools([first, skip("a"), skip("a_dup1"), second])
  let assert Error(_) = before_tools(users)
}

pub fn tool_error_test() {
  let #(journal, replies) = examples.fixture(examples.ToolError)
  assert replay.check("test", journal, replies, examples.done)
    == Ok(run.Finished)
}

pub fn interruption_requires_a_durable_stop_test() {
  let #(journal, replies) = examples.fixture(examples.Interrupted)
  assert replay.check("test", journal, replies, sessions.Stopped)
    == Ok(run.Interrupted(5))
  let assert Error(_) = replay.check("test", journal, replies, examples.done)
  let assert Error(_) = replay.check("test", journal, replies, sessions.Running)
  let assert Error(_) =
    replay.check("test", journal, replies, sessions.Stopping)
  let assert Error(_) =
    replay.check("test", journal, replies, sessions.Failed("lost"))
  let assert [opening, reply, _] = journal
  assert replay.check("test", [opening], [], sessions.Stopped)
    == Ok(run.Interrupted(2))
  assert replay.check("test", [opening, reply], replies, sessions.Stopped)
    == Ok(run.Interrupted(3))
}

pub fn changed_raw_call_is_the_first_difference_and_is_private_test() {
  let #(journal, replies) = examples.fixture(examples.Success)
  let assert [first, ..rest] = replies
  let altered =
    replay.Reply(
      ..first,
      output: string.replace(first.output, "read", "private"),
    )
  let assert Error(detail) =
    replay.check("test", journal, [altered, ..rest], examples.done)
  assert string.contains(detail, "step 2")
  assert string.contains(detail, "expected")
  assert string.contains(detail, "actual")
  assert !string.contains(detail, "private")
}

pub fn missing_extra_and_reordered_inputs_are_refused_test() {
  let #(journal, replies) = examples.fixture(examples.Success)
  let assert [opening, reply, marks, results, final] = journal
  let assert [first, last] = replies
  let assert Error(_) = replay.check("test", journal, [first], examples.done)
  let assert Error(_) =
    replay.check("test", journal, [first, last, last], examples.done)
  let assert Error(_) =
    replay.check("test", journal, [last, first], examples.done)
  let assert Error(_) =
    replay.check("test", journal, replies, sessions.Done("{}", ""))
  assert replay.check("test", journal, replies, sessions.Stopped)
    == Ok(run.Interrupted(8))
  let assert Error(_) =
    replay.check("test", [opening, reply, marks], replies, sessions.Stopped)
  let assert Error(_) =
    replay.check(
      "test",
      [opening, reply, results, marks, final],
      replies,
      examples.done,
    )
  let reversed = history.Batch(..marks, events: list.reverse(marks.events))
  let assert Error(_) =
    replay.check(
      "test",
      [opening, reply, reversed, results, final],
      replies,
      examples.done,
    )
  let legacy = history.Batch(..opening, replay: "")
  let assert Error(_) =
    replay.check(
      "test",
      [legacy, reply, marks, results, final],
      replies,
      examples.done,
    )
}

pub fn a_different_request_prefix_is_not_the_same_turn_test() {
  let opening = [agent_loop.user_message("private question")]
  let config =
    agent_loop.turn_config(
      tools: [agent_loop.shared_tool("read", "Read", json.object([]))],
      request_limit: 2,
      context_window: 0,
      max_output_tokens: 0,
    )
  let call = agent_loop.tool_call(id: "id", name: "read", arguments: "{}")
  let answer = agent_loop.assistant_message("", "reason", [call])
  let result = agent_loop.tool_result_message("id", "result")
  let ask =
    run.Ask(
      1,
      0,
      agent_loop.completion("", "reason", [call], agent_loop.tool_use()),
    )
  let steps = [
    ask,
    run.Save([agent_loop.said(answer)], [answer]),
    run.Save([agent_loop.dispatched("id")], []),
    run.Execute([call], [agent_loop.returned("id", "result")]),
    run.Save([agent_loop.said(result)], [
      agent_loop.tool_result_message("id", "changed"),
    ]),
    run.Ask(2, 0, agent_loop.completion("done", "", [], agent_loop.stopped())),
  ]
  assert run.verify(opening, config, [], steps, examples.done)
    == Error(
      "step 6: expected saved request messages; actual different messages",
    )
  let other =
    agent_loop.tool_call(id: "id", name: "read", arguments: "{\"x\":1}")
  let wrong = list.append(list.take(steps, 3), [run.Execute([other], [])])
  let assert Error(divergence) =
    run.verify(opening, config, [], wrong, sessions.Stopped)
  assert string.contains(divergence, "step 4: expected saved dispatch batch")
}
