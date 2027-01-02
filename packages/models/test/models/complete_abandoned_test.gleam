//// A request that was marked sent and has no saved answer: the hub died
//// between the send and the settlement, or the send is still running. No
//// database.

import gleam/bit_array
import gleam/bool
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import model_admission
import models
import models/complete/billing
import models/complete/handler
import models/complete/retry
import models/complete/series
import models/domain
import models/ports
import storage

const input = "{\"messages\":[]}"

/// `send_ms` of the policy below plus the margin of 5000 ms.
const longest_send_ms = 6000

fn allowed_route() -> domain.Route {
  let assert Ok(route) =
    domain.route(
      name: "model-a",
      price_version: "v1",
      input_price: 500_000,
      output_price: 2_000_000,
      max_output_tokens: 100,
    )
  route
}

fn answer() -> domain.Answer {
  domain.Answer(
    model: "model-a",
    output: "hi",
    input_tokens: 5,
    output_tokens: 7,
    cache: domain.no_cache,
  )
}

/// The given request ids were sent this long ago; every other id is new.
fn meter(inbox: Subject(String), sent: List(#(String, Int))) -> ports.Meter {
  ports.Meter(
    replay: ports.InOrder,
    reserve: fn(request) {
      process.send(inbox, "reserve " <> request.request_id)
      Ok(Nil)
    },
    mark_sent: fn(id, _) {
      process.send(inbox, "mark_sent " <> id)
      case list.key_find(sent, id) {
        Ok(_) -> Error(ports.AlreadyRequested)
        Error(Nil) -> Ok(Nil)
      }
    },
    settle: fn(id, _) {
      process.send(inbox, "settle " <> id)
      Ok(Nil)
    },
    refund: fn(_, _) { Nil },
    sent_age_ms: fn(id) {
      case list.key_find(sent, id) {
        Ok(age) -> Ok(age)
        Error(Nil) -> Error(ports.MeterRefused("unknown request"))
      }
    },
  )
}

fn answers(
  inbox: Subject(String),
  saved: List(#(String, ports.SavedAnswer)),
) -> ports.Answers {
  ports.Answers(
    find: fn(id) {
      process.send(inbox, "find " <> id)
      Ok(option.from_result(list.key_find(saved, id)))
    },
    save: fn(id, _) {
      process.send(inbox, "save " <> id)
      Ok(Nil)
    },
  )
}

fn saved(digest: String) -> ports.SavedAnswer {
  ports.SavedAnswer(
    input_digest: digest,
    model: "model-a",
    output: "hi",
    input_tokens: 5,
    output_tokens: 7,
    cache: domain.no_cache,
    input_bytes: 0,
    route: "model-a",
  )
}

fn complete(
  inbox: Subject(String),
  meter: ports.Meter,
  answers: ports.Answers,
  refusals: Int,
) -> Result(handler.Completion, handler.Refusal) {
  complete_under(inbox, meter, answers, refusals, fn(policy) { policy })
}

fn complete_under(
  inbox: Subject(String),
  meter: ports.Meter,
  answers: ports.Answers,
  refusals: Int,
  limited: fn(retry.Policy) -> retry.Policy,
) -> Result(handler.Completion, handler.Refusal) {
  let assert Ok(policy) =
    retry.policy(
      max_attempts: 3,
      first_pause_ms: 1,
      send_ms: 1000,
      window_ms: 620_000,
    )
  let left: Subject(Nil) = process.new_subject()
  int.range(from: 0, to: refusals, with: Nil, run: fn(_, _) {
    process.send(left, Nil)
  })
  let provider =
    ports.Provider(send: fn(request) {
      process.send(inbox, "send " <> request.request_id)
      case process.receive(left, within: 0) {
        Ok(Nil) ->
          Error(
            ports.Interrupted(failure: domain.Refused(
              status: 429,
              wait: domain.NotAsked,
            )),
          )
        Error(Nil) -> Ok(answer())
      }
    })
  handler.handle(
    meter,
    answers,
    provider,
    limited(policy),
    ports.Timer(now_ms: fn() { 0 }, sleep: fn(_) { Nil }),
    allowed_route(),
    series.Command(
      recovery: None,
      spare: None,
      request_id: "r",
      turn_id: "t",
      account: "a",
      period: "2026-12",
      route: "model-a",
      input: input,
      image: fn(_) { Error(ports.UnknownImage) },
      turn_limit_micro: 1_000_000,
      turn_request_limit: 12,
      show: None,
    ),
    go_on: fn() { True },
  )
}

fn completion(retries: List(String)) -> handler.Completion {
  handler.Completion(
    route: "model-a",
    model: "model-a",
    output: "hi",
    billing: billing.Charged(cost_micro: domain.cost_micro(
      allowed_route(),
      5,
      7,
      domain.no_cache,
    )),
    save_failure: None,
    retries:,
  )
}

fn calls(inbox: Subject(String)) -> List(String) {
  case process.receive(inbox, within: 0) {
    Ok(call) -> [call, ..calls(inbox)]
    Error(Nil) -> []
  }
}

fn refused(
  meter: models.Meter,
  answers: models.Answers,
  inbox: Subject(String),
  failure: models.Failure,
  input: String,
) -> Result(models.Completion, models.Refusal) {
  let assert Ok(policy) =
    models.retry_policy(
      max_attempts: 3,
      first_pause_ms: 1,
      send_ms: 1000,
      window_ms: 6000,
    )
  let provider =
    models.provider(fn(request) {
      process.send(inbox, "send " <> request.request_id)
      Error(models.Interrupted(failure))
    })
  models.complete(
    meter,
    answers,
    provider,
    policy,
    ports.Timer(now_ms: fn() { 0 }, sleep: fn(_) { Nil }),
    models.scoped(allowed_route(), "turn", 0),
    spare: None,
    request_id: "r",
    turn_id: "t",
    account: "a",
    period: "2026-12",
    route: "model-a",
    input:,
    image: fn(_) { Error(models.unknown_image) },
    turn_limit_micro: 1_000_000,
    turn_request_limit: 12,
    show: None,
    go_on: fn() { True },
  )
}

pub fn a_context_refusal_is_replayed_under_its_attempt_without_settling_test() -> Nil {
  let inbox = process.new_subject()
  let receipts = process.new_subject()
  let store =
    ports.Answers(..answers(inbox, []), save: fn(id, receipt) {
      process.send(receipts, #(id, receipt))
      Ok(Nil)
    })
  let meter = meter(inbox, [#("r", longest_send_ms + 1)])
  let text = "{\"messages\":[{\"role\":\"user\",\"content\":\"café\"}]}"
  assert refused(meter, store, inbox, models.ContextOverflow, text)
    == Error(models.ContextRefused)
  assert calls(inbox)
    == [
      "find r",
      "reserve r",
      "mark_sent r",
      "find r/2",
      "reserve r/2",
      "mark_sent r/2",
      "send r/2",
    ]
  let assert Ok(#("r/2", receipt)) = process.receive(receipts, within: 0)
  assert receipt.input_digest
    == models.request_digest(models.scoped(allowed_route(), "turn", 0), text)
  assert #(
      receipt.route,
      receipt.model,
      receipt.input_tokens,
      receipt.output_tokens,
      receipt.cache,
    )
    == #("", "", 0, 0, domain.no_cache)
  assert models.overflow_bytes(receipt)
    == Some(bit_array.byte_size(<<text:utf8>>))
  assert models.overflow_bytes(
      ports.SavedAnswer(..receipt, output: "{\"content\":\"context_overflow\"}"),
    )
    == None
  assert models.overflow_bytes(ports.SavedAnswer(..receipt, route: "model-a"))
    == None

  let replay = answers(inbox, [#("r/2", receipt)])
  assert refused(meter, replay, inbox, models.Lost("timeout"), text)
    == Error(models.ContextRefused)
  assert calls(inbox) == ["find r", "reserve r", "mark_sent r", "find r/2"]
  assert refused(meter, replay, inbox, models.Lost("timeout"), input)
    == Error(models.RequestIdReused)
}

pub fn an_unsaved_refusal_or_a_lost_answer_cannot_authorize_compaction_test() -> Nil {
  let inbox = process.new_subject()
  let store =
    ports.Answers(..answers(inbox, []), save: fn(id, _) {
      process.send(inbox, "save " <> id)
      Error(ports.AnswersUnavailable)
    })
  let meter = meter(inbox, [])
  let assert Error(models.OutcomeUnknown(_, [])) =
    refused(meter, store, inbox, models.ContextOverflow, input)
  assert calls(inbox)
    == ["find r", "reserve r", "mark_sent r", "send r", "save r"]
  assert refused(meter, store, inbox, models.Lost("context_overflow"), input)
    == Error(models.OutcomeUnknown("context_overflow", []))
  assert calls(inbox) == ["find r", "reserve r", "mark_sent r", "send r"]
}

pub fn a_young_send_without_an_answer_may_still_answer_test() -> Nil {
  let inbox = process.new_subject()
  let meter = meter(inbox, [#("r", longest_send_ms)])
  assert complete(inbox, meter, answers(inbox, []), 0)
    == Error(handler.AlreadyRequested)
  assert calls(inbox) == ["find r", "reserve r", "mark_sent r"]
}

/// Maintenance returned the money of `r`, which was never sent.
pub fn a_released_request_is_sent_under_the_next_id_test() -> Nil {
  let inbox = process.new_subject()
  let new = meter(inbox, [])
  let meter =
    ports.Meter(..new, mark_sent: fn(id, in_time) {
      case id {
        "r" -> Error(ports.AlreadyReleased)
        _ -> new.mark_sent(id, in_time)
      }
    })
  assert complete(inbox, meter, answers(inbox, []), 0)
    == Ok(completion(["released"]))
  assert calls(inbox)
    == [
      "find r", "reserve r", "find r/2", "reserve r/2", "mark_sent r/2",
      "send r/2", "save r/2", "settle r/2",
    ]
}

pub fn an_old_settled_send_without_a_saved_answer_is_not_abandoned_test() -> Nil {
  let inbox = process.new_subject()
  let original = meter(inbox, [#("r", longest_send_ms + 1)])
  let settled =
    ports.Meter(..original, mark_sent: fn(id, in_time) {
      case id {
        "r" -> Error(ports.AlreadySettled)
        _ -> original.mark_sent(id, in_time)
      }
    })
  assert complete(inbox, settled, answers(inbox, []), 0)
    == Error(handler.AlreadyRequested)
  assert !list.contains(calls(inbox), "reserve r/2")
}

/// The first reservation is neither settled nor released.
pub fn an_abandoned_send_is_followed_by_one_under_the_next_id_test() -> Nil {
  let inbox = process.new_subject()
  let meter = meter(inbox, [#("r", longest_send_ms + 1)])
  assert complete(inbox, meter, answers(inbox, []), 0)
    == Ok(completion(["no_answer"]))
  assert calls(inbox)
    == [
      "find r", "reserve r", "mark_sent r", "find r/2", "reserve r/2",
      "mark_sent r/2", "send r/2", "save r/2", "settle r/2",
    ]
}

pub fn a_saved_answer_of_a_later_id_is_replayed_test() -> Nil {
  let inbox = process.new_subject()
  let meter = meter(inbox, [#("r", longest_send_ms + 1)])
  let answers = answers(inbox, [#("r/2", saved(domain.digest(input)))])
  assert complete(inbox, meter, answers, 0) == Ok(completion(["no_answer"]))
  assert calls(inbox)
    == ["find r", "reserve r", "mark_sent r", "find r/2", "settle r/2"]
}

pub fn a_saved_answer_of_a_later_id_with_another_input_is_refused_test() -> Nil {
  let inbox = process.new_subject()
  let meter = meter(inbox, [#("r", longest_send_ms + 1)])
  let answers = answers(inbox, [#("r/2", saved("another"))])
  assert complete(inbox, meter, answers, 0) == Error(handler.RequestIdReused)
}

pub fn a_young_later_id_may_still_answer_test() -> Nil {
  let inbox = process.new_subject()
  let meter = meter(inbox, [#("r", longest_send_ms + 1), #("r/2", 10)])
  assert complete(inbox, meter, answers(inbox, []), 0)
    == Error(handler.AlreadyRequested)
  assert !list.contains(calls(inbox), "send r/2")
}

/// Skipped ids are not sends of this call: the provider may still refuse it
/// twice and answer the third time.
pub fn abandoned_ids_do_not_use_up_the_attempts_test() -> Nil {
  let inbox = process.new_subject()
  let meter =
    meter(inbox, [
      #("r", longest_send_ms + 1),
      #("r/2", longest_send_ms + 1),
    ])
  assert complete(inbox, meter, answers(inbox, []), 2)
    == Ok(completion(["no_answer", "no_answer", "http_429", "http_429"]))
  assert list.filter(calls(inbox), fn(call) {
      list.contains(["send r/3", "send r/4", "send r/5"], call)
    })
    == ["send r/3", "send r/4", "send r/5"]
}

pub fn refusals_only_never_follows_an_abandoned_send_test() -> Nil {
  let inbox = process.new_subject()
  let meter = meter(inbox, [#("r", longest_send_ms + 1)])
  assert complete_under(
      inbox,
      meter,
      answers(inbox, []),
      0,
      retry.refusals_only,
    )
    == Error(handler.AlreadyRequested)
  let calls = calls(inbox)
  assert !list.contains(calls, "reserve r/2")
  assert !list.contains(calls, "send r/2")
}

/// The later id was bought after refusals; its answer is not lost, also while
/// the first send still looks young.
pub fn refusals_only_replays_the_answer_of_a_later_id_test() -> Nil {
  use age <- list.each([10, longest_send_ms + 1])
  let inbox = process.new_subject()
  let meter = meter(inbox, [#("r", age)])
  let answers = answers(inbox, [#("r/3", saved(domain.digest(input)))])
  let assert Ok(done) =
    complete_under(inbox, meter, answers, 0, retry.refusals_only)
  assert done.output == "hi"
  assert list.filter(calls(inbox), fn(call) {
      call == "settle r/3" || call == "send r" || call == "reserve r"
    })
    == ["settle r/3"]
}

/// An earlier owner of the turn reserved these ids with another input.
fn superseding(meter: ports.Meter, ids: List(String)) -> ports.Meter {
  ports.Meter(..meter, reserve: fn(request: ports.Reserve) {
    use <- bool.guard(
      list.contains(ids, request.request_id),
      Error(ports.RequestIdReused),
    )
    meter.reserve(request)
  })
  |> model_admission.passing_superseded(fn(_) { Ok(ids) }, fn(request) {
    Ok(!list.contains(ids, request.request_id))
  })
}

pub fn a_new_owner_of_the_turn_sends_its_input_under_the_next_id_test() -> Nil {
  let inbox = process.new_subject()
  let meter = meter(inbox, []) |> superseding(["r", "r/2"])
  assert complete(inbox, meter, answers(inbox, []), 0)
    == Ok(completion(["superseded", "superseded"]))
  assert calls(inbox)
    == [
      "find r/2", "find r", "find r/2", "find r/3", "reserve r/3",
      "mark_sent r/3", "send r/3", "save r/3", "settle r/3",
    ]
}

pub fn a_new_owner_of_the_turn_uses_the_answer_of_the_earlier_one_test() -> Nil {
  let inbox = process.new_subject()
  let meter = meter(inbox, []) |> superseding(["r"])
  let found = answers(inbox, [#("r", saved("another"))])
  assert complete(inbox, meter, found, 0) == Ok(completion([]))
  assert calls(inbox) == ["find r", "settle r"]
  let other = ports.SavedAnswer(..saved("another"), route: "model-b")
  assert complete(inbox, meter, answers(inbox, [#("r", other)]), 0)
    == Error(handler.MeterRefused("answered by model-b"))
}

pub fn an_ordinary_replay_keeps_the_first_answer_test() -> Nil {
  let inbox = process.new_subject()
  let first = saved(domain.digest(input))
  let later = ports.SavedAnswer(..first, output: "later")
  let found = answers(inbox, [#("r", first), #("r/2", later)])
  assert complete(inbox, meter(inbox, []), found, 0) == Ok(completion([]))
  assert calls(inbox) == ["find r", "settle r"]
}

pub fn a_turn_replays_the_highest_answered_attempt_across_gaps_test() -> Nil {
  let inbox = process.new_subject()
  let meter = meter(inbox, []) |> superseding(["r/10", "r/12", "r", "r/2"])
  let first = saved("another")
  let last = ports.SavedAnswer(..first, output: "tenth")
  let found = answers(inbox, [#("r", first), #("r/2", first), #("r/10", last)])
  let assert Ok(done) = complete(inbox, meter, found, 0)
  assert done.output == "tenth"
  assert calls(inbox) == ["find r/12", "find r/10", "settle r/10"]
}

pub fn an_owner_that_cannot_be_read_sends_nothing_test() -> Nil {
  let inbox = process.new_subject()
  let reused =
    ports.Meter(..meter(inbox, []), reserve: fn(_) {
      Error(ports.RequestIdReused)
    })
  use #(ours, refusal) <- list.each([
    #(Ok(True), handler.RequestIdReused),
    #(Error(storage.Unavailable), handler.MeterUnavailable),
  ])
  let meter =
    model_admission.passing_superseded(reused, fn(_) { Ok(["r"]) }, fn(_) {
      ours
    })
  assert complete(inbox, meter, answers(inbox, []), 0) == Error(refusal)
  assert calls(inbox) == ["find r"]
}
