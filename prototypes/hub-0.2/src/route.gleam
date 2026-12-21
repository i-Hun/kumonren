import gleam/list
import gleam/result
import types

pub const model_route = "byteplus/deepseek-v4-1-flash-economy-261214"

pub const provider_model = "deepseek-v4-1-flash-economy-261214"

pub const real_route = "byteplus.modelark.chat.completions"

pub const fake_model_actual = "fake/rule-compare-transport"

pub const fake_route = "fake.rule_compare"

pub const read_tool = "atlas.read"

pub type RawDelta {
  RawDelta(
    kind: String,
    id: String,
    store: String,
    field: String,
    path_a: String,
    path_b: String,
    value_a: Int,
    value_b: Int,
    delta: Int,
    delta_pct: Float,
    citations: List(String),
  )
}

pub type RawAggregate {
  RawAggregate(
    name: String,
    unit: String,
    value_a: Int,
    value_b: Int,
    value: Int,
    delta_pct: Float,
  )
}

pub type ModelOutput {
  ModelOutput(deltas: List(RawDelta), aggregate: RawAggregate, draft: String)
}

pub type ToolCall {
  ToolCall(id: String, name: String, report: String)
}

pub type Message {
  Message(content: String, tool_calls: List(ToolCall))
}

pub type Completion {
  Completion(
    message_json: String,
    input_tokens: Int,
    output_tokens: Int,
    cache_tokens: Int,
    model_actual: String,
    route: String,
    idle_tx: Int,
  )
}

pub type Delta {
  Changed(
    id: String,
    store: String,
    field: String,
    path_a: String,
    path_b: String,
    value_a: Int,
    value_b: Int,
    delta: Int,
    delta_pct: Float,
    citations: List(String),
  )
  Added(
    id: String,
    store: String,
    field: String,
    path_b: String,
    value_b: Int,
    citations: List(String),
  )
  Removed(
    id: String,
    store: String,
    field: String,
    path_a: String,
    value_a: Int,
    citations: List(String),
  )
}

pub type Aggregate {
  Aggregate(
    name: String,
    unit: String,
    value_a: Int,
    value_b: Int,
    value: Int,
    delta_pct: Float,
  )
}

@external(erlang, "route_ffi", "build_messages")
pub fn build_messages(name_a: String, name_b: String) -> String

@external(erlang, "route_ffi", "request_json")
pub fn request_json(
  model: String,
  messages_json: String,
  names: List(String),
) -> String

@external(erlang, "route_ffi", "append_assistant")
pub fn append_assistant(messages_json: String, message_json: String) -> String

@external(erlang, "route_ffi", "append_tool")
pub fn append_tool(
  messages_json: String,
  call_id: String,
  content: String,
) -> String

@external(erlang, "route_ffi", "parse_message")
pub fn parse_message(message_json: String) -> Result(Message, types.Failure)

@external(erlang, "route_ffi", "call")
pub fn call(
  request_id: String,
  model: String,
  request_json: String,
) -> Result(Completion, types.Failure)

@external(erlang, "route_ffi", "parse_output")
pub fn parse_output(output_json: String) -> Result(ModelOutput, types.Failure)

@external(erlang, "route_ffi", "build_answer")
pub fn build_answer(
  trial_id: String,
  output_json: String,
) -> Result(String, types.Failure)

@external(erlang, "route_ffi", "set_fault")
pub fn set_fault(kind: String) -> Nil

@external(erlang, "route_ffi", "fault")
pub fn fault() -> String

@external(erlang, "route_ffi", "call_count")
pub fn call_count() -> Int

@external(erlang, "route_ffi", "reset_calls")
pub fn reset_calls() -> Nil

pub fn classify(
  raw: ModelOutput,
) -> Result(#(List(Delta), Aggregate), types.Failure) {
  use deltas <- result.try(collect(raw.deltas, []))
  let aggregate =
    Aggregate(
      raw.aggregate.name,
      raw.aggregate.unit,
      raw.aggregate.value_a,
      raw.aggregate.value_b,
      raw.aggregate.value,
      raw.aggregate.delta_pct,
    )
  Ok(#(deltas, aggregate))
}

fn collect(
  raws: List(RawDelta),
  acc: List(Delta),
) -> Result(List(Delta), types.Failure) {
  case raws {
    [] -> Ok(list.reverse(acc))
    [raw, ..rest] -> {
      use delta <- result.try(to_delta(raw))
      collect(rest, [delta, ..acc])
    }
  }
}

fn to_delta(raw: RawDelta) -> Result(Delta, types.Failure) {
  case raw.kind {
    "changed" ->
      Ok(Changed(
        raw.id,
        raw.store,
        raw.field,
        raw.path_a,
        raw.path_b,
        raw.value_a,
        raw.value_b,
        raw.delta,
        raw.delta_pct,
        raw.citations,
      ))
    "added" ->
      Ok(Added(
        raw.id,
        raw.store,
        raw.field,
        raw.path_b,
        raw.value_b,
        raw.citations,
      ))
    "removed" ->
      Ok(Removed(
        raw.id,
        raw.store,
        raw.field,
        raw.path_a,
        raw.value_a,
        raw.citations,
      ))
    _ -> Error(types.InvalidOutput)
  }
}

pub fn citations_count(deltas: List(Delta)) -> Int {
  list.fold(deltas, 0, fn(acc, delta) { acc + list.length(citations_of(delta)) })
}

pub fn citations_of(delta: Delta) -> List(String) {
  case delta {
    Changed(citations: citations, ..) -> citations
    Added(citations: citations, ..) -> citations
    Removed(citations: citations, ..) -> citations
  }
}
