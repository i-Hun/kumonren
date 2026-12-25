//// Decisions of the retry policy: examples of every rule and random cases of
//// the whole rule checked against a separate model of it.

import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import models/complete/retry
import models/domain
import qcheck.{type Generator}

fn policy(first_pause_ms: Int, send_ms: Int, window_ms: Int) -> retry.Policy {
  let assert Ok(policy) =
    retry.policy(max_attempts: 3, first_pause_ms:, send_ms:, window_ms:)
  policy
}

fn refused(status: Int, wait: domain.Wait) -> domain.Failure {
  domain.Refused(status:, wait:)
}

pub fn repeatable_statuses_repeat_test() -> Nil {
  use status <- list.each([429, 500, 503, 529])
  assert retry.decide(
      policy(1000, 1000, 620_000),
      1,
      0,
      refused(status, domain.NotAsked),
    )
    == retry.Repeat(after_ms: 1000)
}

/// A timeout (408) and a gateway error (502, 504) mean the answer may have been
/// made and paid for, so they are not repeated.
pub fn other_statuses_stop_test() -> Nil {
  use status <- list.each([400, 401, 403, 404, 408, 413, 422, 502, 504])
  assert retry.decide(
      policy(1000, 1000, 620_000),
      1,
      0,
      refused(status, domain.NotAsked),
    )
    == retry.Stop
}

pub fn a_lost_or_unusable_answer_stops_test() -> Nil {
  use failure <- list.each([
    domain.Lost("timeout"),
    domain.Lost("connection"),
    domain.Lost("invalid_reply"),
    domain.Lost("reply_too_large"),
    domain.Unusable("tls"),
    domain.Unusable("invalid_input"),
  ])
  assert retry.decide(policy(1000, 1000, 620_000), 1, 0, failure) == retry.Stop
}

/// No connection was made, so nothing could be paid and a repeat is safe.
pub fn not_connected_repeats_test() -> Nil {
  assert retry.decide(policy(1000, 1000, 620_000), 1, 0, domain.NotConnected)
    == retry.Repeat(after_ms: 1000)
}

pub fn the_pause_doubles_with_every_attempt_test() -> Nil {
  let policy = policy(1000, 1000, 620_000)
  assert retry.decide(policy, 1, 0, refused(503, domain.NotAsked))
    == retry.Repeat(after_ms: 1000)
  assert retry.decide(policy, 2, 0, refused(503, domain.NotAsked))
    == retry.Repeat(after_ms: 2000)
}

pub fn the_limit_of_attempts_stops_the_series_test() -> Nil {
  let policy = policy(1000, 1000, 620_000)
  assert retry.decide(policy, 3, 0, refused(503, domain.NotAsked)) == retry.Stop
}

/// The ask of the provider wins when it is longer than our own pause.
pub fn an_ask_longer_than_the_pause_is_obeyed_test() -> Nil {
  let policy = policy(1000, 1000, 620_000)
  assert retry.decide(policy, 1, 0, refused(429, domain.AskedMs(5000)))
    == retry.Repeat(after_ms: 5000)
  assert retry.decide(policy, 1, 0, refused(429, domain.AskedMs(500)))
    == retry.Repeat(after_ms: 1000)
}

pub fn an_unreadable_ask_stops_the_series_test() -> Nil {
  assert retry.decide(
      policy(1000, 1000, 620_000),
      1,
      0,
      refused(503, domain.Unreadable),
    )
    == retry.Stop
}

/// The last send must end inside the window: equality fits, one millisecond
/// more does not.
pub fn the_window_is_counted_with_the_send_test() -> Nil {
  let fits = policy(1000, 1000, 3000)
  assert retry.decide(fits, 1, 1000, refused(503, domain.NotAsked))
    == retry.Repeat(after_ms: 1000)
  assert retry.decide(fits, 1, 1001, refused(503, domain.NotAsked))
    == retry.Stop
  assert retry.decide(fits, 2, 0, refused(503, domain.NotAsked))
    == retry.Repeat(after_ms: 2000)
  assert retry.decide(fits, 2, 1, refused(503, domain.NotAsked)) == retry.Stop
}

pub fn a_policy_refuses_values_no_request_can_use_test() -> Nil {
  use #(result, field) <- list.each([
    #(
      retry.policy(max_attempts: 0, first_pause_ms: 1, send_ms: 1, window_ms: 1),
      "max_attempts",
    ),
    #(
      retry.policy(max_attempts: 4, first_pause_ms: 1, send_ms: 1, window_ms: 1),
      "max_attempts",
    ),
    #(
      retry.policy(max_attempts: 1, first_pause_ms: 0, send_ms: 1, window_ms: 1),
      "first_pause_ms",
    ),
    #(
      retry.policy(max_attempts: 1, first_pause_ms: 1, send_ms: 0, window_ms: 1),
      "send_ms",
    ),
    #(
      retry.policy(max_attempts: 1, first_pause_ms: 1, send_ms: 1, window_ms: 0),
      "window_ms",
    ),
  ])
  assert result == Error(retry.InvalidField(field: field))
  assert retry.policy(
      max_attempts: 1,
      first_pause_ms: 1,
      send_ms: 1,
      window_ms: 1,
    )
    != Error(retry.InvalidField(field: field))
}

type Case {
  Case(
    max_attempts: Int,
    first_pause_ms: Int,
    send_ms: Int,
    window_ms: Int,
    attempt: Int,
    elapsed_ms: Int,
    failure: domain.Failure,
  )
}

fn wait() -> Generator(domain.Wait) {
  qcheck.from_generators(qcheck.constant(domain.NotAsked), [
    qcheck.map(qcheck.bounded_int(0, 30_000), fn(ms) { domain.AskedMs(ms) }),
    qcheck.constant(domain.Unreadable),
  ])
}

fn failure() -> Generator(domain.Failure) {
  let status =
    qcheck.from_generators(qcheck.bounded_int(400, 599), [
      qcheck.bounded_int(400, 599),
      qcheck.constant(429),
      qcheck.constant(500),
      qcheck.constant(503),
      qcheck.constant(529),
    ])
  let lost_codes =
    qcheck.from_generators(qcheck.constant("timeout"), [
      qcheck.constant("connection"),
      qcheck.constant("invalid_reply"),
      qcheck.constant("reply_too_large"),
    ])
  let unusable_codes =
    qcheck.from_generators(qcheck.constant("tls"), [
      qcheck.constant("invalid_input"),
    ])
  qcheck.from_generators(
    qcheck.map2(status, wait(), fn(status, wait) {
      domain.Refused(status:, wait:)
    }),
    [
      qcheck.constant(domain.NotConnected),
      qcheck.map(lost_codes, fn(code) { domain.Lost(code:) }),
      qcheck.map(unusable_codes, fn(code) { domain.Unusable(code:) }),
    ],
  )
}

/// A separate model of the rule, written from its words: a retry only after a
/// failure that could not be paid for, before the limit, with a pause at least
/// our growing own and the ask of the provider, and the next send fitting into
/// the window.
fn repeatable(failure: domain.Failure) -> Bool {
  case failure {
    domain.NotConnected -> True
    domain.Refused(status:, ..) -> list.contains([429, 500, 503, 529], status)
    domain.Lost(_) | domain.Unusable(_) -> False
  }
}

fn ask(failure: domain.Failure) -> Option(Int) {
  case failure {
    domain.Refused(wait: domain.AskedMs(ms), ..) -> Some(ms)
    domain.Refused(wait: domain.Unreadable, ..) -> None
    domain.Refused(wait: domain.NotAsked, ..) | domain.NotConnected -> Some(0)
    domain.Lost(_) | domain.Unusable(_) -> Some(0)
  }
}

fn own_pause(first_pause_ms: Int, attempt: Int) -> Int {
  case attempt <= 1 {
    True -> first_pause_ms
    False -> own_pause(first_pause_ms * 2, attempt - 1)
  }
}

fn expected(c: Case) -> retry.Decision {
  case repeatable(c.failure), ask(c.failure) {
    True, Some(asked) -> {
      let pause = int.max(own_pause(c.first_pause_ms, c.attempt), asked)
      case
        c.attempt < c.max_attempts
        && c.elapsed_ms + pause + c.send_ms <= c.window_ms
      {
        True -> retry.Repeat(after_ms: pause)
        False -> retry.Stop
      }
    }
    _, _ -> retry.Stop
  }
}

pub fn random_cases_match_the_rule_test() -> Nil {
  let config =
    qcheck.default_config()
    |> qcheck.with_test_count(500)
    |> qcheck.with_seed(qcheck.seed(50))
  use
    #(
      #(max_attempts, first_pause_ms, send_ms, window_ms, attempt, elapsed_ms),
      failure,
    )
  <- qcheck.run(
    config,
    qcheck.tuple2(
      qcheck.tuple6(
        qcheck.bounded_int(1, 3),
        qcheck.bounded_int(1, 10_000),
        qcheck.bounded_int(1, 10_000),
        qcheck.bounded_int(1, 1_000_000),
        qcheck.bounded_int(1, 5),
        qcheck.bounded_int(0, 200_000),
      ),
      failure(),
    ),
  )
  let assert Ok(policy) =
    retry.policy(max_attempts:, first_pause_ms:, send_ms:, window_ms:)
  let c =
    Case(
      max_attempts:,
      first_pause_ms:,
      send_ms:,
      window_ms:,
      attempt:,
      elapsed_ms:,
      failure:,
    )
  assert retry.decide(policy, attempt, elapsed_ms, failure) == expected(c)
}
