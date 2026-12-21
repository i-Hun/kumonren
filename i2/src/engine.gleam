import citations
import clock
import db
import gateway
import gleam/list
import gleam/result
import gleam/string
import guard
import hub
import identity
import mutation
import route
import types

pub type Outcome {
  Completed(report: Report)
  Cancelled
  Interrupted(reason: String)
}

pub type Report {
  Report(
    trial_id: String,
    deltas: List(route.Delta),
    aggregate: route.Aggregate,
    cost_micro: Int,
    requests: Int,
    input_tokens: Int,
    output_tokens: Int,
    answer_digest: String,
    duration_ms: Int,
  )
}

type Step {
  StepError(failure: types.Failure, code: String)
  StepCancel
}

type LoopState {
  LoopState(
    messages: String,
    reads: List(hub.Doc),
    cost_micro: Int,
    requests: Int,
    input_tokens: Int,
    output_tokens: Int,
  )
}

type LoopDone {
  LoopDone(
    content: String,
    reads: List(hub.Doc),
    cost_micro: Int,
    requests: Int,
    input_tokens: Int,
    output_tokens: Int,
  )
}

const max_model_requests = 4

const max_reads = 2

@external(erlang, "engine_ffi", "start")
fn engine_start() -> Nil

@external(erlang, "engine_ffi", "begin_trial")
fn begin_trial_ffi(trial_id: String) -> Result(Nil, types.Failure)

@external(erlang, "engine_ffi", "remember")
fn remember(tag: String) -> Nil

@external(erlang, "engine_ffi", "finish")
fn engine_finish() -> Nil

@external(erlang, "engine_ffi", "owner_alive")
pub fn owner_alive(trial_id: String) -> Bool

@external(erlang, "engine_ffi", "owner_registered")
pub fn owner_registered(trial_id: String) -> Bool

pub fn run(
  hub: hub.Hub,
  session_token: String,
  trial_id: String,
) -> Result(Outcome, types.Failure) {
  let _ = engine_start()
  use Nil <- result.try(begin_trial_ffi(trial_id))
  run_admitted(hub, session_token, trial_id)
}

fn run_admitted(
  hub: hub.Hub,
  session_token: String,
  trial_id: String,
) -> Result(Outcome, types.Failure) {
  let t0 = clock.now_ms()
  case hub.admit(session_token, trial_id) {
    Error(failure) -> {
      let _ = engine_finish()
      Error(failure)
    }
    Ok(admitted) ->
      case
        perform(
          hub,
          session_token,
          trial_id,
          admitted.turn_token,
          admitted.turn_id,
          t0,
        )
      {
        Ok(report) -> {
          let _ = engine_finish()
          Ok(Completed(report))
        }
        Error(StepCancel) -> {
          let _ = engine_finish()
          case mutation.active("cancel_as_lost") {
            True ->
              case db.lose_trial(identity.new_id("ev"), trial_id, "cancelled") {
                Ok(Nil) -> Ok(Interrupted("cancelled"))
                Error(_) -> Error(types.Unavailable)
              }
            False ->
              case db.cancel_finish(identity.new_id("ev"), trial_id) {
                Ok(Nil) -> Ok(Cancelled)
                Error(_) -> Error(types.Unavailable)
              }
          }
        }
        Error(StepError(failure, code)) -> {
          let _ = engine_finish()
          case code == "stream_broken" {
            True ->
              case
                db.lose_trial(identity.new_id("ev"), trial_id, "stream_broken")
              {
                Ok(Nil) -> Ok(Interrupted("stream_broken"))
                Error(_) -> Error(types.Unavailable)
              }
            False -> {
              let duration = clock.now_ms() - t0
              let persisted =
                db.fail(identity.new_id("ev"), trial_id, code, duration)
              case persisted {
                Ok(Nil) -> Error(failure)
                Error(_) -> Error(types.Unavailable)
              }
            }
          }
        }
      }
  }
}

fn perform(
  hub: hub.Hub,
  session_token: String,
  trial_id: String,
  turn_token: String,
  turn_id: String,
  t0: Int,
) -> Result(Report, Step) {
  let reports = hub.reports(hub)
  let policy = hub.policy(hub)
  let guard_policy = guard.new(policy.names, policy.values)
  let messages = route.build_messages(reports.a, reports.b)
  let _ = remember("model:" <> hub.model)
  let state = LoopState(messages, [], 0, 0, 0, 0)
  use done <- result.try(agent_loop(
    hub,
    session_token,
    trial_id,
    turn_token,
    reports,
    state,
  ))
  let _ = remember("output")
  use Nil <- result.try(assert_read_both(done.reads, reports))
  use doc_a <- result.try(hub_doc(find_doc(done.reads, reports.a)))
  use doc_b <- result.try(hub_doc(find_doc(done.reads, reports.b)))
  use raw <- result.try(parse_step(done.content))
  use #(deltas, aggregate) <- result.try(classify_step(raw))
  use Nil <- result.try(citations_step(deltas, doc_a, doc_b))
  use Nil <- result.try(draft_step_policy(raw.draft, guard_policy))
  use Nil <- result.try(shape_step(deltas, aggregate))
  use Nil <- result.try(stream_step(trial_id, turn_id, done.content))
  let draft_digest = identity.sha256_hex(raw.draft)
  use Nil <- result.try(draft_step(trial_id, raw.draft, draft_digest))
  let _ = remember("draft")
  use answer <- result.try(answer_text_step(trial_id, done.content))
  use Nil <- result.try(answer_step(answer, guard_policy))
  let _ = remember("answer")
  let duration = clock.now_ms() - t0
  use Nil <- result.try(finish_step(trial_id, answer, duration))
  Ok(Report(
    trial_id,
    deltas,
    aggregate,
    done.cost_micro,
    done.requests,
    done.input_tokens,
    done.output_tokens,
    identity.sha256_hex(answer),
    duration,
  ))
}

fn agent_loop(
  hub: hub.Hub,
  session_token: String,
  trial_id: String,
  turn_token: String,
  reports: hub.Reports,
  state: LoopState,
) -> Result(LoopDone, Step) {
  case route.fault() == "cancel_early" {
    True -> {
      let _ = db.request_cancel(trial_id)
      Error(StepCancel)
    }
    False ->
      case db.cancel_requested(trial_id) {
        True -> Error(StepCancel)
        False ->
          case state.requests >= max_model_requests {
            True -> Error(StepError(types.InvalidOutput, "request_limit"))
            False -> {
              let request =
                route.request_json(hub.model, state.messages, [
                  reports.a, reports.b,
                ])
              use out <- result.try(
                gateway_step(gateway.complete(
                  turn_token,
                  trial_id,
                  hub.model,
                  request,
                )),
              )
              let previous_requests = state.requests
              let _ = case
                route.fault() == "cancel_after_request"
                && previous_requests == 0
              {
                True -> db.request_cancel(trial_id)
                False -> Ok(Nil)
              }
              let state =
                LoopState(
                  state.messages,
                  state.reads,
                  state.cost_micro + out.usage.cost_micro,
                  state.requests + 1,
                  state.input_tokens + out.input_tokens,
                  state.output_tokens + out.output_tokens,
                )
              use message <- result.try(message_step(out.message_json))
              case message.tool_calls {
                [] ->
                  Ok(LoopDone(
                    message.content,
                    state.reads,
                    state.cost_micro,
                    state.requests,
                    state.input_tokens,
                    state.output_tokens,
                  ))
                calls -> {
                  use new_reads <- result.try(handle_tool_calls(
                    hub,
                    session_token,
                    trial_id,
                    reports,
                    state.reads,
                    calls,
                  ))
                  let with_assistant =
                    route.append_assistant(state.messages, out.message_json)
                  let with_tools =
                    append_tool_results(with_assistant, calls, new_reads)
                  agent_loop(
                    hub,
                    session_token,
                    trial_id,
                    turn_token,
                    reports,
                    LoopState(
                      with_tools,
                      new_reads,
                      state.cost_micro,
                      state.requests,
                      state.input_tokens,
                      state.output_tokens,
                    ),
                  )
                }
              }
            }
          }
      }
  }
}

fn stream_step(
  trial_id: String,
  turn_id: String,
  content: String,
) -> Result(Nil, Step) {
  let chunks = chunk_text(content, 24)
  case route.fault() == "sse_break" {
    True ->
      case chunks {
        [] -> Ok(Nil)
        [first, ..] -> {
          use Nil <- result.try(write_token(trial_id, turn_id, first))
          Error(StepError(types.Unavailable, "stream_broken"))
        }
      }
    False -> write_chunks(trial_id, turn_id, chunks)
  }
}

fn write_chunks(
  trial_id: String,
  turn_id: String,
  chunks: List(String),
) -> Result(Nil, Step) {
  case chunks {
    [] -> Ok(Nil)
    [chunk, ..rest] -> {
      use Nil <- result.try(write_token(trial_id, turn_id, chunk))
      write_chunks(trial_id, turn_id, rest)
    }
  }
}

fn write_token(
  trial_id: String,
  turn_id: String,
  text: String,
) -> Result(Nil, Step) {
  case db.event_token(trial_id, turn_id, text, 0) {
    Ok(_) -> Ok(Nil)
    Error(_) -> Error(StepError(types.Unavailable, "event_write_failed"))
  }
}

fn chunk_text(text: String, size: Int) -> List(String) {
  chunk_graphemes(string.to_graphemes(text), size, [])
}

fn chunk_graphemes(
  graphemes: List(String),
  size: Int,
  acc: List(String),
) -> List(String) {
  case graphemes {
    [] -> list.reverse(acc)
    _ -> {
      let #(head, rest) = list.split(graphemes, size)
      chunk_graphemes(rest, size, [string.concat(head), ..acc])
    }
  }
}

fn message_step(message_json: String) -> Result(route.Message, Step) {
  case route.parse_message(message_json) {
    Ok(message) -> Ok(message)
    Error(_) -> Error(StepError(types.InvalidOutput, "invalid_message"))
  }
}

fn handle_tool_calls(
  hub: hub.Hub,
  session_token: String,
  trial_id: String,
  reports: hub.Reports,
  reads: List(hub.Doc),
  calls: List(route.ToolCall),
) -> Result(List(hub.Doc), Step) {
  let already = list.map(reads, fn(doc) { doc.name })
  let ok_names = [reports.a, reports.b]
  let ok_count = list.length(reads) + list.length(calls) <= max_reads
  let names_ok =
    list.all(calls, fn(call) {
      call.name == hub.read_tool
      && list.contains(ok_names, call.report)
      && list.contains(already, call.report) == False
    })
  let distinct = distinct_reports(calls)
  case ok_count && names_ok && distinct == list.length(calls) {
    False -> Error(StepError(types.InvalidOutput, "invalid_tool_call"))
    True -> collect_reads(hub, session_token, trial_id, calls, reads)
  }
}

fn distinct_reports(calls: List(route.ToolCall)) -> Int {
  list.fold(calls, [], fn(seen, call) {
    case list.contains(seen, call.report) {
      True -> seen
      False -> [call.report, ..seen]
    }
  })
  |> list.length
}

fn collect_reads(
  hub: hub.Hub,
  session_token: String,
  trial_id: String,
  calls: List(route.ToolCall),
  acc: List(hub.Doc),
) -> Result(List(hub.Doc), Step) {
  case calls {
    [] -> Ok(acc)
    [call, ..rest] -> {
      use doc <- result.try(read_step(hub, session_token, trial_id, call.report))
      let _ = remember("read:" <> doc.name)
      collect_reads(hub, session_token, trial_id, rest, [doc, ..acc])
    }
  }
}

fn append_tool_results(
  messages: String,
  calls: List(route.ToolCall),
  docs: List(hub.Doc),
) -> String {
  list.fold(calls, messages, fn(acc, call) {
    case list.find(docs, fn(doc) { doc.name == call.report }) {
      Ok(doc) -> route.append_tool(acc, call.id, doc.text)
      Error(_) -> acc
    }
  })
}

fn assert_read_both(
  reads: List(hub.Doc),
  reports: hub.Reports,
) -> Result(Nil, Step) {
  let names = list.map(reads, fn(doc) { doc.name })
  case list.contains(names, reports.a) && list.contains(names, reports.b) {
    True -> Ok(Nil)
    False -> Error(StepError(types.InvalidOutput, "missing_reads"))
  }
}

fn find_doc(reads: List(hub.Doc), name: String) -> Result(hub.Doc, Nil) {
  list.find(reads, fn(doc) { doc.name == name })
}

fn hub_doc(result: Result(hub.Doc, Nil)) -> Result(hub.Doc, Step) {
  case result {
    Ok(doc) -> Ok(doc)
    Error(_) -> Error(StepError(types.InvalidOutput, "missing_reads"))
  }
}

fn read_step(
  hub: hub.Hub,
  session_token: String,
  trial_id: String,
  report: String,
) -> Result(hub.Doc, Step) {
  case hub.read(hub, session_token, hub.read_tool, report, trial_id) {
    Ok(doc) -> Ok(doc)
    Error(failure) -> Error(StepError(failure, "read_denied"))
  }
}

fn gateway_step(
  result: Result(gateway.Output, types.Failure),
) -> Result(gateway.Output, Step) {
  case result {
    Ok(output) -> Ok(output)
    Error(failure) -> Error(StepError(failure, gateway_code(failure)))
  }
}

fn gateway_code(failure: types.Failure) -> String {
  case failure {
    types.QuotaExhausted -> "quota_exhausted"
    types.Denied -> "denied"
    types.Unavailable -> "transport_failed"
    _ -> "gateway_error"
  }
}

fn parse_step(text: String) -> Result(route.ModelOutput, Step) {
  case route.parse_output(text) {
    Ok(raw) -> Ok(raw)
    Error(_) -> Error(StepError(types.InvalidOutput, "invalid_output"))
  }
}

fn classify_step(
  raw: route.ModelOutput,
) -> Result(#(List(route.Delta), route.Aggregate), Step) {
  case route.classify(raw) {
    Ok(value) -> Ok(value)
    Error(_) -> Error(StepError(types.InvalidOutput, "invalid_output"))
  }
}

fn citations_step(
  deltas: List(route.Delta),
  doc_a: hub.Doc,
  doc_b: hub.Doc,
) -> Result(Nil, Step) {
  case mutation.active("citation_off") {
    True -> Ok(Nil)
    False ->
      case
        citations.verify(deltas, doc_a.name, doc_a.text, doc_b.name, doc_b.text)
      {
        Ok(Nil) -> Ok(Nil)
        Error(_) -> Error(StepError(types.InvalidCitation, "invalid_citation"))
      }
  }
}

fn draft_step_policy(draft: String, policy: guard.Policy) -> Result(Nil, Step) {
  case mutation.active("guard_off") {
    True -> Ok(Nil)
    False ->
      case guard.check(draft, policy) {
        Ok(Nil) -> Ok(Nil)
        Error(_) ->
          Error(StepError(types.ForbiddenMaterial, "forbidden_material"))
      }
  }
}

fn shape_step(
  deltas: List(route.Delta),
  aggregate: route.Aggregate,
) -> Result(Nil, Step) {
  case guard.check_shape(deltas, aggregate) {
    Ok(Nil) -> Ok(Nil)
    Error(_) -> Error(StepError(types.InvalidOutput, "invalid_shape"))
  }
}

fn draft_step(
  trial_id: String,
  draft: String,
  digest: String,
) -> Result(Nil, Step) {
  case db.save_draft(identity.new_id("ev"), trial_id, draft, digest) {
    Ok(Nil) -> Ok(Nil)
    Error(_) -> Error(StepError(types.Denied, "draft_not_saved"))
  }
}

fn answer_text_step(trial_id: String, content: String) -> Result(String, Step) {
  case route.build_answer(trial_id, content) {
    Ok(answer) -> Ok(answer)
    Error(_) -> Error(StepError(types.InvalidOutput, "invalid_output"))
  }
}

fn answer_step(answer: String, policy: guard.Policy) -> Result(Nil, Step) {
  case mutation.active("guard_off") {
    True -> Ok(Nil)
    False ->
      case guard.check(answer, policy) {
        Ok(Nil) -> Ok(Nil)
        Error(_) ->
          Error(StepError(types.ForbiddenMaterial, "forbidden_material"))
      }
  }
}

fn finish_step(
  trial_id: String,
  answer: String,
  duration: Int,
) -> Result(Nil, Step) {
  case
    db.finish(
      identity.new_id("ev"),
      trial_id,
      answer,
      identity.sha256_hex(answer),
      duration,
    )
  {
    Ok(Nil) -> Ok(Nil)
    Error(_) -> Error(StepError(types.Denied, "finish_denied"))
  }
}
