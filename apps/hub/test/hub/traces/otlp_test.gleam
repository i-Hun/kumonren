//// The JSON of a trace as a receiver of OTLP reads it.

import audit
import gleam/dict
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import history
import hub/traces/otlp
import hub/traces/settings.{type Texts, TextsLeftOut, TextsSent}
import hub/traces/synthetic.{type Span}

const first = "turn-1/model-1"

const second = "turn-1/model-1/2"

const third = "turn-1/model-2"

/// The digests of `turn-1`, `turn-1/root`, `turn-1/model/turn-1/model-1` and
/// `turn-1/tool/1/a`, from `sha256sum`.
const trace_id = "974cad2dd603827b06e9e6affa3de03d"

/// The digest of `s-1`.
const session_id = "6a840baf5d8c3ff241688aeb14546e65"

const root_id = "35ca17adc2d12162"

const model_id = "7c45039f80465eac"

const tool_id = "601652f504e1672a"

fn steps() -> List(audit.Recorded) {
  [
    synthetic.opened(),
    synthetic.reserved(10, first),
    synthetic.released(11, first),
    synthetic.reserved(12, second),
    synthetic.shown(13, second),
    synthetic.answered(20, second),
    synthetic.reserved(30, third),
  ]
}

fn events() -> List(history.Event) {
  [
    history.Said(history.System("the rules")),
    history.Said(history.User("the \"question\"\n")),
    synthetic.called("the reply", ["a", "b", "c", "d"]),
    history.CallStarted("a"),
    synthetic.result("a", "the result"),
    synthetic.result("b", "the refusal"),
    history.CallStarted("c"),
  ]
}

fn sent(end: audit.Recorded, texts: Texts) -> List(Span) {
  let assert Ok(built) =
    synthetic.build(list.append(steps(), [end]), [], events())
  synthetic.spans(otlp.body(built, texts))
}

fn seconds(second: Int) -> Int {
  { 1_700_000_000 + second } * 1_000_000_000
}

pub fn a_turn_is_a_span_with_its_requests_and_calls_under_it_test() -> Nil {
  let assert [root, ..under] =
    sent(synthetic.event(200, "turn.done", []), TextsLeftOut)
  assert root
    == synthetic.Span(
      trace_id:,
      span_id: root_id,
      parent: None,
      name: "invoke_agent",
      kind: 1,
      started: seconds(0),
      ended: seconds(200),
      attributes: dict.from_list([
        #("gen_ai.operation.name", "invoke_agent"),
        #("gen_ai.conversation.id", session_id),
        #("kumonren.turn.id", "turn-1"),
        #("kumonren.outcome", "done"),
        #("kumonren.turn.input_tokens", "#100"),
        #("kumonren.turn.output_tokens", "#10"),
        #("kumonren.turn.cost_micro", "#120"),
      ]),
      status: None,
    )
  assert list.length(under) == 7
  assert list.length(list.unique(list.map(under, fn(span) { span.span_id })))
    == 7
  use span <- list.each(under)
  assert span.trace_id == trace_id
  assert span.parent == Some(root_id)
}

pub fn a_model_request_has_its_tokens_and_cost_test() -> Nil {
  let assert [_, refused, answered, unknown, ..] =
    sent(synthetic.event(200, "turn.done", []), TextsLeftOut)
  let asked = [
    #("gen_ai.operation.name", "chat"),
    #("gen_ai.request.model", "route-1"),
  ]
  assert refused
    == synthetic.Span(
      trace_id:,
      span_id: model_id,
      parent: Some(root_id),
      name: "chat route-1",
      kind: 3,
      started: seconds(10),
      ended: seconds(11),
      attributes: dict.from_list([#("kumonren.outcome", "released"), ..asked]),
      status: Some(2),
    )
  assert answered.attributes
    == dict.from_list([
      #("kumonren.outcome", "answered"),
      #("gen_ai.response.model", "model-a"),
      #("gen_ai.usage.input_tokens", "#100"),
      #("gen_ai.usage.output_tokens", "#10"),
      #("kumonren.cost_micro", "#120"),
      ..asked
    ])
  assert answered.status == None
  assert unknown.attributes
    == dict.from_list([#("kumonren.outcome", "unknown"), ..asked])
  assert unknown.status == Some(2)
  assert unknown.ended == seconds(200)
}

pub fn a_tool_call_has_its_outcome_test() -> Nil {
  let assert [_, _, _, _, returned, skipped, unknown, not_run] =
    sent(synthetic.event(200, "turn.done", []), TextsLeftOut)
  assert returned
    == synthetic.Span(
      trace_id:,
      span_id: tool_id,
      parent: Some(root_id),
      name: "execute_tool tool.a",
      kind: 1,
      started: seconds(104),
      ended: seconds(105),
      attributes: dict.from_list([
        #("gen_ai.operation.name", "execute_tool"),
        #("gen_ai.tool.name", "tool.a"),
        #("kumonren.outcome", "returned"),
      ]),
      status: None,
    )
  assert synthetic.attribute(skipped, "kumonren.outcome") == Some("skipped")
  // It never started, so the tool may not exist.
  assert skipped.name == "execute_tool other"
  assert skipped.status == None
  assert synthetic.attribute(unknown, "kumonren.outcome") == Some("unknown")
  assert unknown.status == Some(2)
  assert synthetic.attribute(not_run, "kumonren.outcome") == Some("not_run")
  assert not_run.status == None
}

pub fn a_failed_turn_is_an_error_and_a_stopped_one_is_not_test() -> Nil {
  let failed =
    synthetic.event(200, "turn.failed", [#("code", audit.Code("no_budget"))])
  let assert [root, ..] = sent(failed, TextsLeftOut)
  assert synthetic.attribute(root, "kumonren.outcome") == Some("failed")
  assert synthetic.attribute(root, "error.type") == Some("no_budget")
  assert root.status == Some(2)
  let assert [root, ..] =
    sent(synthetic.event(200, "turn.stopped", []), TextsLeftOut)
  assert synthetic.attribute(root, "kumonren.outcome") == Some("stopped")
  assert synthetic.attribute(root, "error.type") == None
  assert root.status == None
}

pub fn texts_go_only_when_they_are_asked_for_test() -> Nil {
  let end = synthetic.event(200, "turn.done", [])
  let assert Ok(built) =
    synthetic.build(list.append(steps(), [end]), [], events())
  let without = otlp.body(built, TextsLeftOut)
  list.each(
    ["question", "the r", "\\\"of\\\"", "messages", "gen_ai.tool.call"],
    fn(text) {
      assert !string.contains(without, text)
    },
  )
  let assert [root, refused, answered, _, returned, skipped, unknown, _] =
    sent(end, TextsSent)
  assert synthetic.messages(root, "gen_ai.input.messages")
    == [#("user", "the \"question\"\n")]
  assert synthetic.messages(answered, "gen_ai.output.messages")
    == [#("assistant", "the reply")]
  assert synthetic.attribute(refused, "gen_ai.output.messages") == None
  assert synthetic.attribute(returned, "gen_ai.tool.call.arguments")
    == Some("{\"of\":\"a\"}")
  assert synthetic.attribute(returned, "gen_ai.tool.call.result")
    == Some("the result")
  assert synthetic.attribute(skipped, "gen_ai.tool.call.result")
    == Some("the refusal")
  assert synthetic.attribute(unknown, "gen_ai.tool.call.result") == None
  let with = otlp.body(built, TextsSent)
  assert !string.contains(with, "the rules")
  assert !string.contains(with, "synthetic reasoning")
}

/// It is cut before it is encoded, so the JSON stays whole.
pub fn a_long_text_is_cut_test() -> Nil {
  let long = string.repeat("\"é", 5000)
  let assert Ok(built) =
    synthetic.build(
      [
        synthetic.opened(),
        synthetic.reserved(1, first),
        synthetic.shown(1, first),
        synthetic.answered(2, first),
        synthetic.event(3, "turn.done", []),
      ],
      [],
      [
        history.Said(history.User(long)),
        history.Said(
          history.ModelReply(long, "", [history.ToolCall("a", "t", long)]),
        ),
        synthetic.result("a", long),
      ],
    )
  let assert [root, model, tool] = synthetic.spans(otlp.body(built, TextsSent))
  let cut = string.repeat("\"é", 4096)
  assert synthetic.messages(root, "gen_ai.input.messages") == [#("user", cut)]
  assert synthetic.messages(model, "gen_ai.output.messages")
    == [#("assistant", cut)]
  assert synthetic.attribute(tool, "gen_ai.tool.call.arguments") == Some(cut)
  assert synthetic.attribute(tool, "gen_ai.tool.call.result") == Some(cut)
}

/// The names of MCP tools come from their servers.
pub fn a_name_that_is_no_identifier_is_sent_as_other_test() -> Nil {
  let named = fn(name) {
    let call = history.ToolCall("a", name, "{}")
    let assert Ok(built) =
      synthetic.build(
        [synthetic.opened(), synthetic.event(1, "turn.done", [])],
        [],
        [
          history.Said(history.ModelReply("", "", [call])),
          history.CallStarted("a"),
        ],
      )
    let assert [_, tool] = synthetic.spans(otlp.body(built, TextsSent))
    let assert Some(attribute) = synthetic.attribute(tool, "gen_ai.tool.name")
    assert tool.name == "execute_tool " <> attribute
    attribute
  }
  list.each(["atlas.read", "a_B-9:/x", string.repeat("x", 64)], fn(name) {
    assert named(name) == name
  })
  use name <- list.each(["", "the secret", "naïve", string.repeat("x", 65)])
  assert named(name) == "other"
}
