//// Rules of the usage module, without a database.

import gleam/list
import gleam/option.{None, Some}
import gleam/string
import usage/domain

const id_limit = 128

fn valid_request() -> domain.Request {
  let assert Ok(request) =
    domain.request(
      request_id: "r-1",
      turn_id: "t-1",
      account: "a-1",
      period: "2026-12",
      route: "chat",
      request_digest: "sha256:abc",
      price_version: "v1",
      maximum_micro: 100,
      turn_limit_micro: 1000,
      turn_request_limit: 3,
      shares: [],
    )
  request
}

fn refused(result: Result(a, domain.Refusal)) -> domain.Refusal {
  let assert Error(invalid) = result
  invalid
}

fn field_of(result: Result(a, domain.Refusal)) -> String {
  let assert domain.Invalid(field:) = refused(result)
  field
}

fn measured() -> domain.Measured {
  let assert Ok(measured) =
    domain.measured(
      model_actual: "model-1",
      input_tokens: 10,
      output_tokens: 20,
      cost_micro: 50,
      cached_input_tokens: 0,
      cache_write_tokens: 0,
    )
  measured
}

fn other_measured(cost_micro: Int) -> domain.Measured {
  let assert Ok(measured) =
    domain.measured(
      model_actual: "model-1",
      input_tokens: 10,
      output_tokens: 20,
      cost_micro:,
      cached_input_tokens: 0,
      cache_write_tokens: 0,
    )
  measured
}

fn budget(
  limit_micro limit_micro: Int,
  reserved_micro reserved_micro: Int,
  settled_micro settled_micro: Int,
) -> domain.Budget {
  domain.Budget(limit_micro:, reserved_micro:, settled_micro:)
}

pub fn valid_request_keeps_its_fields_test() -> Nil {
  let request = valid_request()
  assert domain.request_id(request) == "r-1"
  assert domain.turn_id(request) == "t-1"
  assert domain.account(request) == "a-1"
  assert domain.period(request) == "2026-12"
  assert domain.route(request) == "chat"
  assert domain.request_digest(request) == "sha256:abc"
  assert domain.price_version(request) == "v1"
  assert domain.maximum_micro(request) == 100
  assert domain.turn_limit_micro(request) == 1000
  assert domain.turn_request_limit(request) == 3
}

pub fn invalid_identifiers_are_named_test() -> Nil {
  let too_long = string.repeat("a", id_limit + 1)
  let request = fn(field, value) {
    let assert Ok(valid) = request_raw()
    domain.request(
      request_id: case field == "request_id" {
        True -> value
        False -> domain.request_id(valid)
      },
      turn_id: case field == "turn_id" {
        True -> value
        False -> domain.turn_id(valid)
      },
      account: case field == "account" {
        True -> value
        False -> domain.account(valid)
      },
      period: case field == "period" {
        True -> value
        False -> domain.period(valid)
      },
      route: case field == "route" {
        True -> value
        False -> domain.route(valid)
      },
      request_digest: case field == "request_digest" {
        True -> value
        False -> domain.request_digest(valid)
      },
      price_version: case field == "price_version" {
        True -> value
        False -> domain.price_version(valid)
      },
      maximum_micro: 100,
      turn_limit_micro: 1000,
      turn_request_limit: 3,
      shares: [],
    )
  }
  list.each(
    [
      "request_id",
      "turn_id",
      "account",
      "period",
      "route",
      "request_digest",
      "price_version",
    ],
    fn(field) {
      assert field_of(request(field, "")) == field
      assert field_of(request(field, "a b")) == field
      assert field_of(request(field, "ж")) == field
      assert field_of(request(field, too_long)) == field
    },
  )
}

fn request_raw() -> Result(domain.Request, domain.Refusal) {
  domain.request(
    request_id: "r-1",
    turn_id: "t-1",
    account: "a-1",
    period: "2026-12",
    route: "chat",
    request_digest: "sha256:abc",
    price_version: "v1",
    maximum_micro: 100,
    turn_limit_micro: 1000,
    turn_request_limit: 3,
    shares: [],
  )
}

pub fn invalid_amounts_are_named_test() -> Nil {
  let request_with = fn(maximum_micro, turn_limit_micro, turn_request_limit) {
    domain.request(
      request_id: "r-1",
      turn_id: "t-1",
      account: "a-1",
      period: "2026-12",
      route: "chat",
      request_digest: "sha256:abc",
      price_version: "v1",
      maximum_micro:,
      turn_limit_micro:,
      turn_request_limit:,
      shares: [],
    )
  }
  // A free model holds nothing.
  let assert Ok(free) = request_with(0, 1000, 3)
  assert domain.maximum_micro(free) == 0
  assert field_of(request_with(-1, 1000, 3)) == "maximum_micro"
  assert field_of(request_with(domain.max_micro + 1, 1000, 3))
    == "maximum_micro"
  assert field_of(request_with(1, -1, 3)) == "turn_limit_micro"
  assert field_of(request_with(1, domain.max_micro + 1, 3))
    == "turn_limit_micro"
  let assert Ok(zero_limit) = request_with(1, 0, 3)
  assert domain.turn_limit_micro(zero_limit) == 0
  assert field_of(request_with(1, 0, 0)) == "turn_request_limit"
  assert field_of(request_with(1, 0, -1)) == "turn_request_limit"
  assert field_of(request_with(1, 0, domain.max_micro + 1))
    == "turn_request_limit"
  let assert Ok(one_request) = request_with(1, 0, 1)
  assert domain.turn_request_limit(one_request) == 1
}

pub fn invalid_measure_is_named_test() -> Nil {
  let measure = fn(model_actual, input_tokens, output_tokens, cost_micro) {
    domain.measured(
      model_actual:,
      input_tokens:,
      output_tokens:,
      cost_micro:,
      cached_input_tokens: 0,
      cache_write_tokens: 0,
    )
  }
  assert field_of(measure("", 10, 20, 50)) == "model_actual"
  assert field_of(measure("a b", 10, 20, 50)) == "model_actual"
  assert field_of(measure("model-1", 0, 20, 50)) == "input_tokens"
  assert field_of(measure("model-1", 10, -1, 50)) == "output_tokens"
  assert field_of(measure("model-1", 10, 20, -1)) == "cost_micro"
  let assert Ok(free) = measure("model-1", 10, 20, 0)
  assert domain.cost_micro(free) == 0
  let assert Ok(zero_output) = measure("model-1", 10, 0, 50)
  assert domain.output_tokens(zero_output) == 0
}

pub fn check_id_names_the_request_field_test() -> Nil {
  assert domain.check_id("r-1") == Ok(Nil)
  assert domain.check_id("") == Error(domain.Invalid(field: "request_id"))
}

pub fn check_limit_covers_zero_test() -> Nil {
  assert domain.check_limit(0) == Ok(Nil)
  assert domain.check_limit(domain.max_micro) == Ok(Nil)
  assert domain.check_limit(-1) == Error(domain.Invalid(field: "limit_micro"))
}

pub fn a_full_budget_is_named_before_another_refusal_test() -> Nil {
  let first = fn(budget, found) {
    domain.first_refusal(
      budget,
      valid_request(),
      found,
      payer_headroom_micro: 0,
    )
  }
  // The request asks for 100.
  let #(room, full) = #(
    Some(budget(350, 100, 150)),
    Some(budget(349, 100, 150)),
  )
  assert first(room, domain.TurnLimitReached) == domain.TurnLimitReached
  assert first(full, domain.TurnLimitReached) == domain.BudgetExhausted
  assert first(full, domain.RequestIdReused) == domain.RequestIdReused
  assert first(None, domain.RequestIdReused) == domain.UnknownBudget
}

/// The caps already count the request.
pub fn admit_fits_under_every_cap_test() -> Nil {
  let admit = fn(caps) {
    domain.admit(
      caps,
      domain.Turn(used_micro: 901, requests: 0),
      valid_request(),
      payer_headroom_micro: 0,
    )
  }
  assert admit([domain.Cap("person/p", 100, 100)])
    == Error(domain.TurnLimitReached)
  assert admit([
      domain.Cap("person/p", 100, 100),
      domain.Cap("team/a", 100, 101),
      domain.Cap("team/b", 100, 101),
    ])
    == Error(domain.LimitReached("team/a"))
}

pub fn admit_checks_the_turn_test() -> Nil {
  let request = valid_request()
  let admit = fn(used_micro) {
    domain.admit(
      [],
      domain.Turn(used_micro:, requests: 0),
      request,
      payer_headroom_micro: 0,
    )
  }
  assert admit(900) == Ok(Nil)
  assert admit(901) == Error(domain.TurnLimitReached)
}

pub fn admit_counts_the_requests_of_the_turn_test() -> Nil {
  let request = valid_request()
  let admit = fn(requests) {
    domain.admit(
      [],
      domain.Turn(used_micro: 0, requests:),
      request,
      payer_headroom_micro: 0,
    )
  }
  assert admit(2) == Ok(Nil)
  assert admit(3) == Error(domain.TurnRequestsExhausted)
  assert admit(4) == Error(domain.TurnRequestsExhausted)
}

pub fn admit_names_the_first_limit_that_is_reached_test() -> Nil {
  let request = valid_request()
  let exhausted = domain.Turn(used_micro: 901, requests: 3)
  let admit = fn(turn) {
    domain.admit([], turn, request, payer_headroom_micro: 0)
  }
  assert admit(exhausted) == Error(domain.TurnLimitReached)
  assert admit(domain.Turn(..exhausted, used_micro: 900))
    == Error(domain.TurnRequestsExhausted)
}

pub fn mark_sent_succeeds_once_test() -> Nil {
  assert domain.mark_sent(domain.Reserved) == Ok(Nil)
  assert domain.mark_sent(domain.Sent) == Error(domain.AlreadySent)
  assert domain.mark_sent(domain.Settled) == Error(domain.AlreadySettled)
  assert domain.mark_sent(domain.Released) == Error(domain.AlreadyReleased)
}

pub fn release_only_an_unsent_reservation_test() -> Nil {
  assert domain.release(domain.Reserved) == Ok(domain.Apply)
  assert domain.release(domain.Released) == Ok(domain.AlreadyDone)
  assert domain.release(domain.Sent) == Error(domain.AlreadySent)
  assert domain.release(domain.Settled) == Error(domain.AlreadySettled)
}

pub fn refund_only_a_sent_reservation_test() -> Nil {
  assert domain.refund(domain.Sent) == Ok(domain.Apply)
  assert domain.refund(domain.Released) == Ok(domain.AlreadyDone)
  assert domain.refund(domain.Reserved) == Error(domain.NotSent)
  assert domain.refund(domain.Settled) == Error(domain.AlreadySettled)
}

pub fn settle_only_a_sent_reservation_test() -> Nil {
  let measured = measured()
  assert domain.settle(domain.Reserved, None, measured) == Error(domain.NotSent)
  assert domain.settle(domain.Released, None, measured)
    == Error(domain.AlreadyReleased)
  assert domain.settle(domain.Sent, None, measured) == Ok(domain.Apply)
}

pub fn settle_is_idempotent_and_refuses_another_cost_test() -> Nil {
  let measured = measured()
  assert domain.settle(domain.Settled, Some(measured), measured)
    == Ok(domain.AlreadyDone)
  assert domain.settle(domain.Settled, Some(measured), other_measured(51))
    == Error(domain.SettledDifferently)
  assert domain.settle(domain.Settled, None, measured)
    == Error(domain.SettledDifferently)
}

pub fn a_request_replay_needs_equal_data_test() -> Nil {
  let request = valid_request()
  let same =
    domain.Stored(
      turn_id: "t-1",
      account: "a-1",
      period: "2026-12",
      route: "chat",
      request_digest: "sha256:abc",
      price_version: "v1",
      maximum_micro: 100,
    )
  assert domain.matches(request, same)
  // One changed field is enough to make a stored request another request.
  list.each(
    [
      domain.Stored(..same, turn_id: "t-2"),
      domain.Stored(..same, account: "a-2"),
      domain.Stored(..same, period: "2027-01"),
      domain.Stored(..same, route: "other"),
      domain.Stored(..same, request_digest: "sha256:other"),
      domain.Stored(..same, price_version: "v2"),
      domain.Stored(..same, maximum_micro: 101),
    ],
    fn(other) {
      assert !domain.matches(request, other)
    },
  )
}

pub fn cached_and_written_tokens_are_parts_of_the_input_test() -> Nil {
  let measure = fn(cached_input_tokens, cache_write_tokens) {
    domain.measured(
      model_actual: "model-1",
      input_tokens: 10,
      output_tokens: 20,
      cached_input_tokens:,
      cache_write_tokens:,
      cost_micro: 50,
    )
  }
  let assert Ok(_) = measure(6, 4)
  assert field_of(measure(-1, 0)) == "cached_input_tokens"
  assert field_of(measure(0, -1)) == "cache_write_tokens"
  assert field_of(measure(6, 5)) == "cached_input_tokens"
}
