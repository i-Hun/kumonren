import citations
import clock
import db
import gateway
import gleam/result
import guard
import hub
import identity
import mutation
import route
import types

pub type Report {
  Report(
    trial_id: String,
    deltas: List(route.Delta),
    aggregate: route.Aggregate,
    usage: db.Usage,
    answer_digest: String,
    duration_ms: Int,
  )
}

type Step {
  StepError(failure: types.Failure, code: String)
}

@external(erlang, "engine_ffi", "start")
fn engine_start() -> Nil

@external(erlang, "engine_ffi", "begin_trial")
fn begin_trial_ffi(trial_id: String) -> Result(Nil, types.Failure)

@external(erlang, "engine_ffi", "remember")
fn remember(tag: String) -> Nil

@external(erlang, "engine_ffi", "finish")
fn engine_finish() -> Nil

pub fn run(
  hub: hub.Hub,
  session_token: String,
  trial_id: String,
) -> Result(Report, types.Failure) {
  let _ = engine_start()
  use Nil <- result.try(begin_trial_ffi(trial_id))
  run_admitted(hub, session_token, trial_id)
}

fn run_admitted(
  hub: hub.Hub,
  session_token: String,
  trial_id: String,
) -> Result(Report, types.Failure) {
  let t0 = clock.now_ms()
  case hub.admit(session_token, trial_id) {
    Error(failure) -> {
      let _ = engine_finish()
      Error(failure)
    }
    Ok(admitted) ->
      case perform(hub, session_token, trial_id, admitted.turn_token, t0) {
        Ok(report) -> {
          let _ = engine_finish()
          Ok(report)
        }
        Error(StepError(failure, code)) -> {
          let duration = clock.now_ms() - t0
          let persisted =
            db.fail(identity.new_id("ev"), trial_id, code, duration)
          let _ = engine_finish()
          case persisted {
            Ok(Nil) -> Error(failure)
            Error(_) -> Error(types.Unavailable)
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
  t0: Int,
) -> Result(Report, Step) {
  let reports = hub.reports(hub)
  use doc_a <- result.try(read_step(hub, session_token, trial_id, reports.a))
  let _ = remember("read:" <> doc_a.name)
  use doc_b <- result.try(read_step(hub, session_token, trial_id, reports.b))
  let _ = remember("read:" <> doc_b.name)
  let policy = hub.policy(hub)
  let guard_policy = guard.new(policy.names, policy.values)
  let input =
    route.build_input(trial_id, doc_a.name, doc_a.text, doc_b.name, doc_b.text)
  let _ = remember("model:" <> hub.model)
  use output <- result.try(
    gateway_step(gateway.complete(turn_token, trial_id, hub.model, input)),
  )
  let _ = remember("output")
  use #(raw, deltas, aggregate) <- result.try(validate(
    output,
    doc_a,
    doc_b,
    guard_policy,
  ))
  let draft_digest = identity.sha256_hex(raw.draft)
  use Nil <- result.try(draft_step(trial_id, raw.draft, draft_digest))
  let _ = remember("draft")
  let answer = route.build_answer(trial_id, output.text)
  use Nil <- result.try(answer_step(answer, guard_policy))
  let _ = remember("answer")
  let duration = clock.now_ms() - t0
  use Nil <- result.try(finish_step(trial_id, answer, duration))
  Ok(Report(
    trial_id,
    deltas,
    aggregate,
    output.usage,
    identity.sha256_hex(answer),
    duration,
  ))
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

fn validate(
  output: gateway.Output,
  doc_a: hub.Doc,
  doc_b: hub.Doc,
  policy: guard.Policy,
) -> Result(#(route.ModelOutput, List(route.Delta), route.Aggregate), Step) {
  use raw <- result.try(parse_step(output.text))
  use #(deltas, aggregate) <- result.try(classify_step(raw))
  use Nil <- result.try(citations_step(deltas, doc_a, doc_b))
  use Nil <- result.try(draft_step_policy(raw.draft, policy))
  use Nil <- result.try(shape_step(deltas, aggregate))
  Ok(#(raw, deltas, aggregate))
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
