//// Behaviour of the complete slice with a fake meter, answers store and
//// scripted provider. All three write every call into one subject, so the test
//// sees their order.

import gleam/erlang/process.{type Subject}
import gleam/list
import gleam/option.{type Option, None, Some}
import models/complete/handler
import models/domain
import models/ports

const input = "{\"messages\":[]}"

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
  )
}

fn command(route: String) -> handler.Command {
  handler.Command(
    request_id: "r-1",
    turn_id: "t-1",
    account: "a-1",
    period: "2026-12",
    route: route,
    input: input,
    turn_limit_micro: 1_000_000,
    turn_request_limit: 12,
  )
}

fn fake_meter(
  inbox: Subject(String),
  reserve_result: Result(Nil, ports.MeterError),
  mark_sent_result: Result(Nil, ports.MeterError),
  settle_result: Result(Nil, ports.MeterError),
) -> ports.Meter {
  ports.Meter(
    reserve: fn(_request) {
      process.send(inbox, "reserve")
      reserve_result
    },
    mark_sent: fn(_request_id) {
      process.send(inbox, "mark_sent")
      mark_sent_result
    },
    settle: fn(_request_id, _usage) {
      process.send(inbox, "settle")
      settle_result
    },
  )
}

fn fake_answers(
  inbox: Subject(String),
  find_result: Result(Option(ports.SavedAnswer), ports.AnswerError),
  save_result: Result(Nil, ports.AnswerError),
) -> ports.Answers {
  ports.Answers(
    find: fn(_request_id) {
      process.send(inbox, "find")
      find_result
    },
    save: fn(_request_id, _saved) {
      process.send(inbox, "save")
      save_result
    },
  )
}

fn empty_answers(inbox: Subject(String)) -> ports.Answers {
  fake_answers(inbox, Ok(None), Ok(Nil))
}

fn fake_provider(
  inbox: Subject(String),
  result: Result(domain.Answer, ports.Interrupted),
) -> ports.Provider {
  ports.Provider(send: fn(_request) {
    process.send(inbox, "send")
    result
  })
}

fn calls(inbox: Subject(String)) -> List(String) {
  case process.receive(inbox, within: 0) {
    Ok(call) -> [call, ..calls(inbox)]
    Error(Nil) -> []
  }
}

pub fn gateway_refuses_other_model_test() {
  let inbox: Subject(String) = process.new_subject()
  let meter = fake_meter(inbox, Ok(Nil), Ok(Nil), Ok(Nil))
  let provider = fake_provider(inbox, Ok(answer()))
  assert handler.handle(
      meter,
      empty_answers(inbox),
      provider,
      allowed_route(),
      command("model-b"),
    )
    == Error(handler.RouteNotAllowed)
  assert calls(inbox) == []
}

pub fn calls_happen_in_one_order_test() {
  let inbox: Subject(String) = process.new_subject()
  let meter = fake_meter(inbox, Ok(Nil), Ok(Nil), Ok(Nil))
  let provider = fake_provider(inbox, Ok(answer()))
  let route = allowed_route()
  assert handler.handle(
      meter,
      empty_answers(inbox),
      provider,
      route,
      command("model-a"),
    )
    == Ok(handler.Completion(
      model: "model-a",
      output: "hi",
      billing: handler.Charged(cost_micro: domain.cost_micro(route, 5, 7)),
      save_failure: None,
    ))
  assert calls(inbox)
    == ["find", "reserve", "mark_sent", "send", "save", "settle"]
}

pub fn each_call_gets_the_exact_values_test() {
  let route = allowed_route()
  let maximum = domain.maximum_micro(route, input)
  let digest = domain.digest(input)
  let answer_costs = domain.cost_micro(route, 5, 7)
  let meter =
    ports.Meter(
      reserve: fn(request) {
        assert request.request_id == "r-1"
        assert request.turn_id == "t-1"
        assert request.account == "a-1"
        assert request.period == "2026-12"
        assert request.route == "model-a"
        assert request.maximum_micro == maximum
        assert request.request_digest == digest
        assert request.price_version == "v1"
        assert request.turn_limit_micro == 1_000_000
        assert request.turn_request_limit == 12
        Ok(Nil)
      },
      mark_sent: fn(request_id) {
        assert request_id == "r-1"
        Ok(Nil)
      },
      settle: fn(request_id, settled) {
        assert request_id == "r-1"
        assert settled.model_actual == "model-a-2026"
        assert settled.input_tokens == 5
        assert settled.output_tokens == 7
        assert settled.cost_micro == answer_costs
        Ok(Nil)
      },
    )
  let answers =
    ports.Answers(
      find: fn(request_id) {
        assert request_id == "r-1"
        Ok(None)
      },
      save: fn(request_id, saved) {
        assert request_id == "r-1"
        assert saved.input_digest == digest
        assert saved.model == "model-a-2026"
        assert saved.output == "hi"
        assert saved.input_tokens == 5
        assert saved.output_tokens == 7
        Ok(Nil)
      },
    )
  let provider =
    ports.Provider(send: fn(request) {
      assert request.request_id == "r-1"
      assert request.route == "model-a"
      assert request.input == input
      assert request.max_output_tokens == domain.max_output_tokens(route)
      Ok(domain.Answer(
        model: "model-a-2026",
        output: "hi",
        input_tokens: 5,
        output_tokens: 7,
      ))
    })
  assert handler.handle(meter, answers, provider, route, command("model-a"))
    == Ok(handler.Completion(
      model: "model-a-2026",
      output: "hi",
      billing: handler.Charged(cost_micro: answer_costs),
      save_failure: None,
    ))
}

pub fn a_saved_answer_is_replayed_without_reserve_or_send_test() {
  let inbox: Subject(String) = process.new_subject()
  let route = allowed_route()
  let answer_costs = domain.cost_micro(route, 5, 7)
  let meter =
    ports.Meter(
      reserve: fn(_) {
        process.send(inbox, "reserve")
        Ok(Nil)
      },
      mark_sent: fn(_) {
        process.send(inbox, "mark_sent")
        Ok(Nil)
      },
      settle: fn(request_id, settled) {
        process.send(inbox, "settle")
        assert request_id == "r-1"
        assert settled.model_actual == "model-a-2026"
        assert settled.input_tokens == 5
        assert settled.output_tokens == 7
        assert settled.cost_micro == answer_costs
        Ok(Nil)
      },
    )
  let answers =
    fake_answers(
      inbox,
      Ok(
        Some(ports.SavedAnswer(
          input_digest: domain.digest(input),
          model: "model-a-2026",
          output: "saved",
          input_tokens: 5,
          output_tokens: 7,
        )),
      ),
      Ok(Nil),
    )
  let provider = fake_provider(inbox, Ok(answer()))
  assert handler.handle(meter, answers, provider, route, command("model-a"))
    == Ok(handler.Completion(
      model: "model-a-2026",
      output: "saved",
      billing: handler.Charged(cost_micro: answer_costs),
      save_failure: None,
    ))
  assert calls(inbox) == ["find", "settle"]
}

pub fn a_saved_answer_with_another_digest_is_a_reused_key_test() {
  let inbox: Subject(String) = process.new_subject()
  let meter = fake_meter(inbox, Ok(Nil), Ok(Nil), Ok(Nil))
  let answers =
    fake_answers(
      inbox,
      Ok(
        Some(ports.SavedAnswer(
          input_digest: domain.digest(
            "{\"messages\":[{\"role\":\"user\",\"content\":\"x\"}]}",
          ),
          model: "model-a",
          output: "saved",
          input_tokens: 5,
          output_tokens: 7,
        )),
      ),
      Ok(Nil),
    )
  let provider = fake_provider(inbox, Ok(answer()))
  assert handler.handle(
      meter,
      answers,
      provider,
      allowed_route(),
      command("model-a"),
    )
    == Error(handler.RequestIdReused)
  assert calls(inbox) == ["find"]
}

pub fn a_failed_find_is_retryable_and_sends_nothing_test() {
  use failure <- list.each([
    ports.AnswersUnavailable,
    ports.AnswersFailed(detail: "db down"),
  ])
  let inbox: Subject(String) = process.new_subject()
  let meter = fake_meter(inbox, Ok(Nil), Ok(Nil), Ok(Nil))
  let answers = fake_answers(inbox, Error(failure), Ok(Nil))
  let provider = fake_provider(inbox, Ok(answer()))
  assert handler.handle(
      meter,
      answers,
      provider,
      allowed_route(),
      command("model-a"),
    )
    == Error(handler.AnswersUnavailable)
  assert calls(inbox) == ["find"]
}

pub fn a_failed_save_still_returns_and_settles_the_answer_test() {
  use failure <- list.each([
    ports.AnswersFailed(detail: "db down"),
    ports.AnswersUnavailable,
  ])
  let inbox: Subject(String) = process.new_subject()
  let route = allowed_route()
  let meter = fake_meter(inbox, Ok(Nil), Ok(Nil), Ok(Nil))
  let answers = fake_answers(inbox, Ok(None), Error(failure))
  let provider = fake_provider(inbox, Ok(answer()))
  assert handler.handle(meter, answers, provider, route, command("model-a"))
    == Ok(handler.Completion(
      model: "model-a",
      output: "hi",
      billing: handler.Charged(cost_micro: domain.cost_micro(route, 5, 7)),
      save_failure: Some(failure),
    ))
  assert calls(inbox)
    == ["find", "reserve", "mark_sent", "send", "save", "settle"]
}

pub fn an_unusable_saved_answer_stays_held_on_replay_test() {
  let inbox: Subject(String) = process.new_subject()
  let route = allowed_route()
  let maximum = domain.maximum_micro(route, input)
  let meter = fake_meter(inbox, Ok(Nil), Ok(Nil), Ok(Nil))
  let answers =
    fake_answers(
      inbox,
      Ok(
        Some(ports.SavedAnswer(
          input_digest: domain.digest(input),
          model: "model-a",
          output: "hi",
          input_tokens: 0,
          output_tokens: 7,
        )),
      ),
      Ok(Nil),
    )
  let provider = fake_provider(inbox, Ok(answer()))
  assert handler.handle(meter, answers, provider, route, command("model-a"))
    == Ok(handler.Completion(
      model: "model-a",
      output: "hi",
      billing: handler.Held(maximum_micro: maximum, reason: handler.NoUsage),
      save_failure: None,
    ))
  assert calls(inbox) == ["find"]
}

pub fn reserve_refusals_never_send_test() {
  let refusals = [
    #(ports.BudgetExhausted, handler.BudgetExhausted),
    #(ports.TurnLimitReached, handler.TurnLimitReached),
    #(ports.TurnRequestsExhausted, handler.TurnRequestsExhausted),
    #(ports.RequestIdReused, handler.RequestIdReused),
    #(ports.AlreadyRequested, handler.AlreadyRequested),
    #(ports.AlreadyReleased, handler.AlreadyReleased),
    #(ports.MeterUnavailable, handler.MeterUnavailable),
    #(ports.MeterRefused(detail: "no"), handler.MeterRefused(detail: "no")),
  ]
  list.each(refusals, fn(pair) {
    let inbox: Subject(String) = process.new_subject()
    let meter = fake_meter(inbox, Error(pair.0), Ok(Nil), Ok(Nil))
    let provider = fake_provider(inbox, Ok(answer()))
    assert handler.handle(
        meter,
        empty_answers(inbox),
        provider,
        allowed_route(),
        command("model-a"),
      )
      == Error(pair.1)
    assert calls(inbox) == ["find", "reserve"]
  })
}

pub fn mark_sent_refusals_never_send_test() {
  let refusals = [
    #(ports.BudgetExhausted, handler.BudgetExhausted),
    #(ports.TurnLimitReached, handler.TurnLimitReached),
    #(ports.TurnRequestsExhausted, handler.TurnRequestsExhausted),
    #(ports.RequestIdReused, handler.RequestIdReused),
    #(ports.AlreadyRequested, handler.AlreadyRequested),
    #(ports.AlreadyReleased, handler.AlreadyReleased),
    #(ports.MeterUnavailable, handler.MeterUnavailable),
    #(ports.MeterRefused(detail: "no"), handler.MeterRefused(detail: "no")),
  ]
  list.each(refusals, fn(pair) {
    let inbox: Subject(String) = process.new_subject()
    let meter = fake_meter(inbox, Ok(Nil), Error(pair.0), Ok(Nil))
    let provider = fake_provider(inbox, Ok(answer()))
    assert handler.handle(
        meter,
        empty_answers(inbox),
        provider,
        allowed_route(),
        command("model-a"),
      )
      == Error(pair.1)
    assert calls(inbox) == ["find", "reserve", "mark_sent"]
  })
}

pub fn interrupted_answer_is_outcome_unknown_test() {
  let inbox: Subject(String) = process.new_subject()
  let meter = fake_meter(inbox, Ok(Nil), Ok(Nil), Ok(Nil))
  let provider = fake_provider(inbox, Error(ports.Interrupted(code: "timeout")))
  assert handler.handle(
      meter,
      empty_answers(inbox),
      provider,
      allowed_route(),
      command("model-a"),
    )
    == Error(handler.OutcomeUnknown(code: "timeout"))
  assert calls(inbox) == ["find", "reserve", "mark_sent", "send"]
}

pub fn answer_without_usage_is_saved_and_held_test() {
  let route = allowed_route()
  let maximum = domain.maximum_micro(route, input)
  list.each([#(0, 5), #(5, -1), #(5, 0)], fn(pair) {
    let inbox: Subject(String) = process.new_subject()
    let meter = fake_meter(inbox, Ok(Nil), Ok(Nil), Ok(Nil))
    let provider =
      fake_provider(
        inbox,
        Ok(domain.Answer(
          model: "model-a",
          output: "hi",
          input_tokens: pair.0,
          output_tokens: pair.1,
        )),
      )
    assert handler.handle(
        meter,
        empty_answers(inbox),
        provider,
        route,
        command("model-a"),
      )
      == Ok(handler.Completion(
        model: "model-a",
        output: "hi",
        billing: handler.Held(maximum_micro: maximum, reason: handler.NoUsage),
        save_failure: None,
      ))
    assert calls(inbox) == ["find", "reserve", "mark_sent", "send", "save"]
  })
}

pub fn failed_settlement_keeps_the_hold_test() {
  let route = allowed_route()
  let maximum = domain.maximum_micro(route, input)
  let failures = [
    #(ports.MeterRefused(detail: "db down"), "db down"),
    #(ports.MeterUnavailable, "meter unavailable"),
    #(ports.BudgetExhausted, "budget exhausted"),
    #(ports.TurnLimitReached, "turn limit reached"),
    #(ports.TurnRequestsExhausted, "turn requests exhausted"),
    #(ports.RequestIdReused, "request id reused"),
    #(ports.AlreadyRequested, "already requested"),
    #(ports.AlreadyReleased, "already released"),
  ]
  list.each(failures, fn(pair) {
    let inbox: Subject(String) = process.new_subject()
    let meter = fake_meter(inbox, Ok(Nil), Ok(Nil), Error(pair.0))
    let provider = fake_provider(inbox, Ok(answer()))
    assert handler.handle(
        meter,
        empty_answers(inbox),
        provider,
        route,
        command("model-a"),
      )
      == Ok(handler.Completion(
        model: "model-a",
        output: "hi",
        billing: handler.Held(
          maximum_micro: maximum,
          reason: handler.NotRecorded(detail: pair.1),
        ),
        save_failure: None,
      ))
    assert calls(inbox)
      == ["find", "reserve", "mark_sent", "send", "save", "settle"]
  })
}

/// Images would break the byte bound of the price, and a field such as `n`
/// would change what is bought.
pub fn anything_but_text_and_tools_is_refused_before_money_test() {
  use refused <- list.each([
    "{\"messages\":[{\"role\":\"user\",\"content\":[{\"type\":\"image_url\",\"image_url\":{\"url\":\"https://x\"}}]}]}",
    "{\"messages\":[],\"n\":2}",
    "{\"messages\":[{\"role\":\"user\",\"content\":\"a\",\"audio\":{}}]}",
    "{\"messages\":[],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"a.b\",\"description\":\"\",\"parameters\":{}}},{\"type\":\"function\",\"function\":{\"name\":\"a_b\",\"description\":\"\",\"parameters\":{}}}]}",
    "not json",
  ])
  let inbox: Subject(String) = process.new_subject()
  let meter = fake_meter(inbox, Ok(Nil), Ok(Nil), Ok(Nil))
  let provider = fake_provider(inbox, Ok(answer()))
  let asked = handler.Command(..command("model-a"), input: refused)
  assert handler.handle(
      meter,
      empty_answers(inbox),
      provider,
      allowed_route(),
      asked,
    )
    == Error(handler.InvalidInput)
  assert calls(inbox) == []
}
