import agent_loop
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import history
import hub/replay
import hub/replay/divergence.{Divergence}
import hub/replay/input
import hub/replay/run
import hub/replay_examples as examples
import sessions

import simplifile

pub fn synthetic_traces_match_test() -> Nil {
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

pub fn success_test() -> Nil {
  let #(journal, replies) = examples.fixture(examples.Success)
  assert replay.check("test", journal, replies, examples.done)
    == Ok(run.Finished)
}

/// An agent without a sandbox has only the tools of the hub.
pub fn an_opening_without_sandbox_tools_is_read_test() -> Nil {
  let assert #([opening, ..], _) = examples.fixture(examples.Success)
  let without = string.replace(opening.replay, "\"read\"", "\"tasks\"")
  assert without != opening.replay
  let assert Ok(input.Opening(reports: [], ..)) = input.read(without)
  Nil
}

pub fn worktree_opening_replays_without_a_paid_answer_test() -> Nil {
  let #(opening, _) = worktree_opening()
  let answer = sessions.Done("{\"text\":\"Selected the worktree.\"}", "")
  assert replay.check("test", [opening], [], answer) == Ok(run.Finished)
  let ordinary =
    history.Batch(
      ..opening,
      replay: string.replace(opening.replay, ",\"worktree\":true", ""),
    )
  assert replay.check("test", [ordinary], [], answer)
    == Error(Divergence(0, divergence.NoOpening))
}

pub fn worktree_opening_replays_steering_before_a_paid_answer_test() -> Nil {
  let #(opening, final) = worktree_opening()
  let correction =
    history.Batch("v1:{\"kind\":\"record\"}", [
      history.Said(history.User("Use the selected checkout.")),
    ])
  let assert #(_, [_, answer]) = examples.fixture(examples.Success)
  assert replay.check(
      "test",
      [opening, correction, final],
      [answer],
      examples.done,
    )
    == Ok(run.Finished)
}

fn worktree_opening() -> #(history.Batch, history.Batch) {
  let assert #([opening, _, _, _, final], _) =
    examples.fixture(examples.Success)
  let marked = string.drop_end(opening.replay, 1) <> ",\"worktree\":true}"
  let events =
    list.append(opening.events, [
      history.Said(history.User("Selected project guidance")),
      history.Said(history.ModelReply("Selected the worktree.", "", [])),
    ])
  #(history.Batch(marked, events), final)
}

pub fn replay_delivers_corrections_only_at_their_recorded_boundary_test() -> Nil {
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
    history.Said(history.ToolResult(
      id,
      "Skipped: the user sent a correction.",
      None,
    ))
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
  Nil
}

pub fn replay_resumes_between_corrections_or_stops_before_asking_test() -> Nil {
  let #(journal, replies) = examples.fixture(examples.Success)
  let assert [opening, reply, marks, results, final] = journal
  let assert [first, last] = replies
  let edit = fn(text) {
    history.Batch(marks.replay, [history.Said(history.User(text))])
  }
  let a = edit("A")
  let b = edit("B")
  let start = [opening, a, b, reply, marks, results, final]
  assert replay.check("test", start, replies, examples.done) == Ok(run.Finished)
  let tools = [opening, reply, marks, results, a, b, final]
  assert replay.check("test", tools, replies, examples.done) == Ok(run.Finished)
  let prefix = [opening, reply, marks, results, a]
  assert replay.check("test", prefix, [first], sessions.Stopped)
    == Ok(run.Interrupted(8))
  assert replay.check("test", [opening, a, b], [], sessions.Stopped)
    == Ok(run.Interrupted(4))
  // A reply without calls also polls before finishing.
  let after_answer = list.append(journal, [a, b])
  assert replay.check("test", after_answer, replies, sessions.Stopped)
    == Ok(run.Interrupted(10))
  let limit =
    string.replace(opening.replay, "request_limit\":3", "request_limit\":2")
  let limited = history.Batch(..opening, replay: limit)
  let at_limit = [limited, ..list.drop(after_answer, 1)]
  assert replay.check("test", at_limit, replies, sessions.Stopped)
    == Ok(run.Interrupted(10))
  let assert Error(_) = replay.check("test", at_limit, replies, examples.done)
  let third =
    history.Batch(
      ..final,
      replay: string.replace(final.replay, "number\":2", "number\":3"),
    )
  let extra = [first, last, replay.Reply(..last, key: "test/model-3")]
  let over = list.append(at_limit, [third])
  assert replay.check("test", over, extra, sessions.Stopped)
    == Error(Divergence(
      10,
      divergence.OtherAction(divergence.ModelRequest, divergence.End),
    ))
  let assert Error(_) = replay.check("test", prefix, [first], examples.done)
  let assert Error(_) = replay.check("test", prefix, replies, sessions.Stopped)
  let wrong_limit =
    history.Batch(
      ..reply,
      replay: string.replace(reply.replay, "tokens\":0", "tokens\":1"),
    )
  let invalid = [opening, a, b, wrong_limit, marks, results, final]
  assert replay.check("test", invalid, replies, examples.done)
    == Error(Divergence(3, divergence.OtherField(divergence.OutputLimit)))
}

pub fn replay_resumes_after_skipped_calls_but_cannot_skip_them_twice_test() -> Nil {
  let #(journal, replies) = examples.fixture(examples.Success)
  let assert [opening, reply, marks, _, final] = journal
  let assert [first, _] = replies
  let skip = fn(id) {
    history.Said(history.ToolResult(
      id,
      "Skipped: the user sent a correction.",
      None,
    ))
  }
  let a =
    history.Batch(marks.replay, [
      skip("a"),
      skip("a_dup1"),
      history.Said(history.User("A")),
    ])
  let b = history.Batch(marks.replay, [history.Said(history.User("B"))])
  let resumed = [opening, reply, a, b, final]
  assert replay.check("test", resumed, replies, examples.done)
    == Ok(run.Finished)
  assert replay.check("test", [opening, reply, a], [first], sessions.Stopped)
    == Ok(run.Interrupted(6))
  let duplicated = [opening, reply, a, a, final]
  let assert Error(_) = replay.check("test", duplicated, replies, examples.done)
  let misplaced = [opening, reply, b, a, final]
  let assert Error(_) = replay.check("test", misplaced, replies, examples.done)
  Nil
}

pub fn tool_error_test() -> Nil {
  let #(journal, replies) = examples.fixture(examples.ToolError)
  assert replay.check("test", journal, replies, examples.done)
    == Ok(run.Finished)
}

pub fn interruption_requires_a_durable_stop_test() -> Nil {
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

pub fn changed_raw_call_is_the_first_difference_and_is_private_test() -> Nil {
  let #(journal, replies) = examples.fixture(examples.Success)
  let assert [first, ..rest] = replies
  let altered =
    replay.Reply(
      ..first,
      output: string.replace(first.output, "read", "private"),
    )
  let assert Error(found) =
    replay.check("test", journal, [altered, ..rest], examples.done)
  let detail = divergence.to_string(found)
  assert string.contains(detail, "step 2")
  assert string.contains(detail, "expected")
  assert string.contains(detail, "actual")
  assert !string.contains(detail, "private")
}

pub fn missing_extra_and_reordered_inputs_are_refused_test() -> Nil {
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
  Nil
}

pub fn a_different_request_prefix_is_not_the_same_turn_test() -> Nil {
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
  let result = agent_loop.tool_result_message("id", "result", None)
  let ask =
    run.Ask(
      1,
      0,
      agent_loop.completion("", "reason", [call], agent_loop.tool_use),
    )
  let steps = [
    ask,
    run.Save([agent_loop.said(answer)], [answer]),
    run.Save([agent_loop.dispatched("id")], []),
    run.Execute([call], [agent_loop.returned("id", "result")]),
    run.Save([agent_loop.said(result)], [
      agent_loop.tool_result_message("id", "changed", None),
    ]),
    run.Ask(2, 0, agent_loop.completion("done", "", [], agent_loop.stopped)),
  ]
  assert run.verify(opening, config, [], steps, examples.done)
    == Error(Divergence(6, divergence.OtherField(divergence.Messages)))
  let other =
    agent_loop.tool_call(id: "id", name: "read", arguments: "{\"x\":1}")
  let wrong = list.append(list.take(steps, 3), [run.Execute([other], [])])
  let assert Error(found) =
    run.verify(opening, config, [], wrong, sessions.Stopped)
  assert string.contains(
    divergence.to_string(found),
    "step 4: expected saved dispatch batch",
  )
}

pub fn a_divergence_says_what_was_expected_and_what_came_test() -> Nil {
  let text = fn(step, cause) { divergence.to_string(Divergence(step, cause)) }
  assert text(
      10,
      divergence.OtherAction(divergence.ModelRequest, divergence.End),
    )
    == "step 10: expected model request; actual end"
  assert text(3, divergence.OtherField(divergence.OutputLimit))
    == "step 3: expected saved request output limit; actual different output limit"
  assert text(6, divergence.OtherField(divergence.Messages))
    == "step 6: expected saved request messages; actual different messages"
}

pub fn replay_stops_the_queue_of_changes_at_the_failed_one_test() -> Nil {
  let calls =
    list.map(["a", "b", "c"], fn(id) {
      history.ToolCall(id:, name: "write", arguments: "{}")
    })
  let raw =
    json.to_string(
      json.object([
        #("content", json.string("")),
        #("reasoning", json.string("")),
        #(
          "tool_calls",
          json.array(calls, fn(call) {
            json.object([
              #("id", json.string(call.id)),
              #("name", json.string(call.name)),
              #("arguments", json.string(call.arguments)),
            ])
          }),
        ),
      ]),
    )
  let #(journal, replies) = examples.fixture(examples.Success)
  let assert [opening, reply, marks, _, final] = journal
  let assert [first, last] = replies
  let writing =
    history.Batch(
      ..opening,
      replay: opening.replay
        |> string.replace("\"name\":\"read\"", "\"name\":\"write\"")
        |> string.replace("\"exclusive\":false", "\"exclusive\":true"),
    )
  let asked =
    history.Batch(reply.replay, [
      history.Said(history.ModelReply("", "", calls)),
    ])
  let reported = fn(id, outcome, events) {
    history.Batch(
      "v1:{\"kind\":\"reports\",\"reports\":[{\"call_id\":\""
        <> id
        <> "\",\"outcome\":\""
        <> outcome
        <> "\"}]}",
      events,
    )
  }
  let said = fn(id, text) { history.Said(history.ToolResult(id, text, None)) }
  let started = fn(id) {
    history.Batch(marks.replay, [history.CallStarted(id)])
  }
  let done_a = reported("a", "returned", [said("a", "ok")])
  let not_run =
    "Not run: an earlier call of this reply failed, was interrupted or has an unknown outcome."
  let failed_b =
    reported("b", "errored", [said("b", "no space"), said("c", not_run)])
  let answers = [replay.Reply(..first, output: raw), last]
  let before = [writing, asked, started("a"), done_a, started("b")]
  let stopped = list.append(before, [failed_b, final])
  assert replay.check("test", stopped, answers, examples.done)
    == Ok(run.Finished)
  // A journal in which the third change ran after the failure differs.
  let went_on =
    list.append(before, [
      reported("b", "errored", [said("b", "no space")]),
      started("c"),
      reported("c", "returned", [said("c", "ok")]),
      final,
    ])
  let assert Error(_) = replay.check("test", went_on, answers, examples.done)
  Nil
}

/// The loop gives the name of an image to the next request, so a replay has to
/// know it.
pub fn a_shown_image_is_replayed_test() -> Nil {
  let #(journal, replies) = examples.fixture(examples.Success)
  let assert [opening, reply, marks, results, final] = journal
  let shown = fn(image) {
    history.Batch(
      ..results,
      events: list.map(results.events, fn(event) {
        case event {
          history.Said(history.ToolResult("a", content, _)) ->
            history.Said(history.ToolResult("a", content, image))
          history.Said(history.ToolResult(..))
          | history.Said(history.System(_))
          | history.Said(history.User(_))
          | history.Said(history.ModelReply(..))
          | history.Compacted(_)
          | history.CallStarted(_)
          | history.CallHeld(_) -> event
        }
      }),
    )
  }
  let with_image = shown(Some(string.repeat("a", 64)))
  assert with_image != results
  assert replay.check(
      "test",
      [opening, reply, marks, with_image, final],
      replies,
      examples.done,
    )
    == Ok(run.Finished)
}

/// The engine puts the project files after the question.
pub fn a_note_after_the_question_is_part_of_the_opening_test() -> Nil {
  let #(journal, replies) = examples.fixture(examples.Success)
  let assert [opening, ..rest] = journal
  let assert [history.Said(_) as system, history.Said(_) as question] =
    opening.events
  let note = history.Said(history.User(history.project_context_opening))
  let noted = history.Batch(opening.replay, [system, question, note])
  let assert Ok(_) =
    replay.check("test", [noted, ..rest], replies, examples.done)
  Nil
}
