import agent_loop
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None}
import gleam/string
import history
import hub/replay
import hub/replay/divergence
import hub/replay/input
import hub/replay/run
import hub/replay_examples as examples
import hub/shared_grant
import sessions

const discovery = ",\"tool_search\":\"v1\""

fn opening_with(
  opening: history.Batch,
  count: Int,
  fields: String,
) -> history.Batch {
  let extra =
    int.range(1, count, "", fn(acc, i) {
      acc
      <> ",{\"name\":\"tool_"
      <> int.to_string(i)
      <> "\",\"description\":\"Other\",\"parameters\":\"{}\",\"exclusive\":false}"
    })
  history.Batch(
    ..opening,
    replay: string.replace(
      opening.replay,
      "false}]",
      "false}" <> extra <> "]" <> fields,
    ),
  )
}

pub fn legacy_large_openings_keep_their_identity_but_cannot_replay_test() -> Nil {
  let assert #([opening, ..], _) = examples.fixture(examples.Success)
  let legacy = opening_with(opening, 65, "")
  let assert Ok(input.Opening("synthetic-model", [], _, worktree: False)) =
    input.read(legacy.replay)
  let comparison =
    legacy.replay
    |> string.replace("\"personal\"", "\"compare_reports\"")
    |> string.replace("\"reports\":[]", "\"reports\":[\"a\",\"b\"]")
  let assert Ok(input.Opening("synthetic-model", ["a", "b"], _, worktree: False)) =
    input.read(comparison)
  assert replay.check("test", [legacy], [], sessions.Stopped)
    == Error(divergence.Divergence(0, divergence.NoOpening))
}

pub fn new_large_openings_require_the_discovery_marker_test() -> Nil {
  let assert #([opening, ..], _) = examples.fixture(examples.Success)
  let write = fn(fields) {
    let assert "v1:" <> body = opening_with(opening, 65, fields).replay
    json.parse(body, input.metadata("synthetic-model", "personal", [], []))
  }
  let assert Error(_) = write("")
  let assert Ok(_) = write(discovery)
  Nil
}

pub fn opening_requires_exactly_the_expected_search_version_test() -> Nil {
  let assert #([opening, ..], _) = examples.fixture(examples.Success)
  let read = fn(count, fields) {
    input.read(opening_with(opening, count, fields).replay)
  }
  let assert Ok(input.Opening(..)) = read(64, "")
  let assert Error(_) = read(64, discovery)
  let assert Error(_) = read(65, ",\"tool_search\":\"v2\"")
  let assert Error(_) = read(65, ",\"tool_search\":1")
  let assert Error(_) = read(65, ",\"tool_search\":null")
  let assert Error(_) = read(65, ",\"extra\":true")
  let assert Error(_) = read(65, discovery <> ",\"extra\":true")
  let assert Ok(input.Opening(..)) = read(65, discovery)
  Nil
}

pub fn only_personal_openings_accept_the_worktree_marker_test() -> Nil {
  let header =
    "{\"kind\":\"opening\",\"model\":\"synthetic-model\",\"profile\":\""
  let limits =
    ",\"request_limit\":3,\"context_window\":0,\"max_output_tokens\":0"
  let tools =
    "[{\"name\":\"read\",\"description\":\"Read\",\"parameters\":\"{}\",\"exclusive\":false}]"
  let marked = ",\"worktree\":true"
  let opening = fn(profile, reports, tools, marker) {
    header
    <> profile
    <> "\",\"reports\":"
    <> reports
    <> ",\"tools\":"
    <> tools
    <> limits
    <> marker
    <> "}"
  }
  let personal = input.metadata("synthetic-model", "personal", [], [])
  let shared = input.metadata("synthetic-model", shared_grant.agent, [], [])
  let comparison =
    input.metadata("synthetic-model", "compare_reports", ["a", "b"], [])
  let assert Ok(_) =
    json.parse(opening("personal", "[]", tools, marked), personal)
  let assert Error(_) =
    json.parse(
      opening("personal", "[]", tools, marked <> ",\"extra\":true"),
      personal,
    )
  let assert Ok(_) = json.parse(opening("personal", "[]", "[]", ""), shared)
  let assert Error(_) =
    json.parse(opening("personal", "[]", "[]", marked), shared)
  let assert Error(_) =
    json.parse(
      opening("compare_reports", "[\"a\",\"b\"]", tools, marked),
      comparison,
    )
  let assert Error(_) =
    input.read_for_replay(
      "v1:" <> opening(shared_grant.agent, "[]", "[]", marked),
    )
  Nil
}

fn paid(
  answer: replay.Reply,
  number: String,
  calls: List(history.ToolCall),
) -> replay.Reply {
  let raw =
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
    ])
  replay.Reply(
    ..answer,
    key: "test/model-" <> number,
    output: json.to_string(raw),
  )
}

fn request(
  first: history.Batch,
  number: String,
  calls: List(history.ToolCall),
) -> history.Batch {
  history.Batch(
    string.replace(first.replay, "number\":1", "number\":" <> number),
    [history.Said(history.ModelReply("", "", calls))],
  )
}

pub fn replay_checks_local_search_results_and_only_dispatches_real_calls_test() -> Nil {
  let assert #([opening, first, mark, _, last], [answer, final]) =
    examples.fixture(examples.Success)
  let large = opening_with(opening, 65, discovery)
  let search = history.ToolCall("s", "search_tools", "{\"query\":\"read\"}")
  let again = history.ToolCall(..search, id: "again")
  let read = history.ToolCall("r", "read", "{}")
  let found = fn(id) {
    history.Said(history.ToolResult(id, "[\"read\"]", None))
  }
  let prefix = [
    large,
    request(first, "1", [search]),
    history.Batch(mark.replay, [history.CallStarted("s")]),
  ]
  let one = paid(answer, "1", [search])
  assert replay.check("test", prefix, [one], sessions.Stopped)
    == Ok(run.Interrupted(4))
  let replies = [
    one,
    paid(answer, "2", [again, read]),
    replay.Reply(..final, key: "test/model-3"),
  ]
  let check = fn(result) {
    let journal =
      list.append(prefix, [
        history.Batch(mark.replay, [result]),
        request(first, "2", [again, read]),
        history.Batch(mark.replay, [
          history.CallStarted("again"),
          history.CallStarted("r"),
        ]),
        history.Batch(
          "v1:{\"kind\":\"reports\",\"reports\":[{\"call_id\":\"r\",\"outcome\":\"returned\"}]}",
          [found("again"), history.Said(history.ToolResult("r", "ok", None))],
        ),
        history.Batch(
          ..last,
          replay: string.replace(last.replay, "number\":2", "number\":3"),
        ),
      ])
    replay.check("test", journal, replies, examples.done)
  }
  assert check(found("s")) == Ok(run.Finished)
  let assert Error(_) =
    check(history.Said(history.ToolResult("s", "[\"tool_1\"]", None)))
  Nil
}

pub fn replay_accepts_an_edit_only_opening_test() -> Nil {
  let assert #([opening, ..], _) = examples.fixture(examples.Success)
  let edit_only =
    opening.replay
    |> string.replace("\"read\"", "\"edit\"")
    |> string.replace("\"exclusive\":false", "\"exclusive\":true")
  check_edit([history.Batch(..opening, replay: edit_only)], [])
}

pub fn replay_accepts_edit_when_search_has_not_loaded_read_test() -> Nil {
  let assert #([opening, first, mark, ..], [answer, ..]) =
    examples.fixture(examples.Success)
  let large = opening_with(opening, 65, discovery)
  // Read is in the catalog, but the search loads only edit.
  let tools =
    string.replace(
      large.replay,
      "\"tools\":[",
      "\"tools\":[{\"name\":\"edit\",\"description\":\"Edit\",\"parameters\":\"{}\",\"exclusive\":true},",
    )
  let search = history.ToolCall("s", "search_tools", "{\"query\":\"edit\"}")
  check_edit(
    [
      history.Batch(..large, replay: tools),
      request(first, "1", [search]),
      history.Batch(mark.replay, [history.CallStarted("s")]),
      history.Batch(mark.replay, [
        history.Said(history.ToolResult("s", "[\"edit\"]", None)),
      ]),
    ],
    [paid(answer, "1", [search])],
  )
}

fn check_edit(prefix: List(history.Batch), replies: List(replay.Reply)) -> Nil {
  let assert #([_, first, mark, _, last], [answer, final]) =
    examples.fixture(examples.Success)
  let number = int.to_string(list.length(replies) + 1)
  let next = int.to_string(list.length(replies) + 2)
  let edit =
    history.ToolCall(
      "e",
      "edit",
      "{\"path\":\"f\",\"old_text\":\"a\",\"new_text\":\"b\"}",
    )
  let journal =
    list.append(prefix, [
      request(first, number, [edit]),
      history.Batch(mark.replay, [history.CallStarted("e")]),
      history.Batch(
        "v1:{\"kind\":\"reports\",\"reports\":[{\"call_id\":\"e\",\"outcome\":\"errored\"}]}",
        [history.Said(history.ToolResult("e", "old_text not found", None))],
      ),
      history.Batch(
        ..last,
        replay: string.replace(last.replay, "number\":2", "number\":" <> next),
      ),
    ])
  let answers =
    list.append(replies, [
      paid(answer, number, [edit]),
      replay.Reply(..final, key: "test/model-" <> next),
    ])
  assert replay.check("test", journal, answers, examples.done)
    == Ok(run.Finished)
}

pub fn replay_rejects_changed_dispatch_identity_order_or_size_test() -> Nil {
  let tools = [agent_loop.shared_tool("read", "Read", json.object([]))]
  let config = agent_loop.turn_config(tools, 2, 0, 0)
  let a = agent_loop.tool_call("a", "read", "{}")
  let b = agent_loop.tool_call("b", "read", "{}")
  let message = agent_loop.assistant_message("", "", [a, b])
  use saved <- list.each([
    [a, agent_loop.tool_call("c", "read", "{}")],
    [a, agent_loop.tool_call("b", "search", "{}")],
    [a, agent_loop.tool_call("b", "read", "{ }")],
    [b, a],
    [a],
    [a, b, b],
  ])
  let steps = [
    run.Ask(1, 0, agent_loop.completion("", "", [a, b], agent_loop.tool_use)),
    run.Save([agent_loop.said(message)], [message]),
    run.Save([agent_loop.dispatched("a"), agent_loop.dispatched("b")], []),
    run.Execute(saved, []),
  ]
  assert run.verify(
      [agent_loop.user_message("read")],
      config,
      [],
      steps,
      sessions.Stopped,
    )
    == Error(divergence.Divergence(4, divergence.OtherCalls))
}
