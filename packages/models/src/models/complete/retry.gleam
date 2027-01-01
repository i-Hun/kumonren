//// Whether a refused model call may be sent again. Pure: the policy, the
//// number of the attempt that just failed and its kind of failure decide; the
//// handler only asks. A request that may already be paid for, because the
//// answer was lost on the way, is repeated too, a limited number of times and
//// each time under a new reservation. Any other doubtful reply stops
//// the series.

import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import models/domain

/// Allow no more than three sends of one request.
const max_attempts_maximum = 3

/// The statuses that say the provider did not make an answer: a repeat cannot
/// buy the same answer twice. A timeout (408) and a gateway error (502, 504)
/// are not among them: the answer may have been made and paid for.
const repeatable_statuses = [429, 500, 503, 529]

/// The statuses that reject the request itself: nothing was made of it.
const rejected_statuses = [400, 401, 403, 404, 413, 422]

/// The statuses of a lost answer: repeated, but never a proof that nothing was
/// paid, so no other model is tried after them.
const lost_statuses = [408, 502, 504]

/// Checked limits of a series. Only `policy` can build one.
pub opaque type Policy {
  Policy(
    max_attempts: Int,
    first_pause_ms: Int,
    send_ms: Int,
    window_ms: Int,
    /// The longest asked wait that is sat out between two sends. Without one
    /// any wait that fits the window is.
    hold_ms: Option(Int),
    /// Whether a refusal for the rate (429) ends the series at once.
    limit_moves: Bool,
    /// Whether nothing is sent again after a send that may have been paid.
    refusals_only: Bool,
  )
}

/// Why there is no policy.
pub type Invalid {
  /// A configuration value no request can use. The field is named.
  InvalidField(field: String)
}

/// What follows a failed attempt.
pub type Decision {
  /// Send the request again under the next request id after the pause.
  Repeat(after_ms: Int)
  Stop
}

/// `send_ms` is how long one send may take and `window_ms` the time a caller
/// waits for an answer, counted from the start of the first send.
pub fn policy(
  max_attempts max_attempts: Int,
  first_pause_ms first_pause_ms: Int,
  send_ms send_ms: Int,
  window_ms window_ms: Int,
) -> Result(Policy, Invalid) {
  use _ <- result.try(
    case max_attempts >= 1 && max_attempts <= max_attempts_maximum {
      True -> Ok(Nil)
      False -> Error(InvalidField(field: "max_attempts"))
    },
  )
  use _ <- result.try(check_positive(first_pause_ms, "first_pause_ms"))
  use _ <- result.try(check_positive(send_ms, "send_ms"))
  use _ <- result.try(check_positive(window_ms, "window_ms"))
  Ok(Policy(
    max_attempts:,
    first_pause_ms:,
    send_ms:,
    window_ms:,
    hold_ms: None,
    limit_moves: False,
    refusals_only: False,
  ))
}

/// The same limits for a caller that waits `window_ms`.
pub fn waiting(policy: Policy, window_ms: Int) -> Policy {
  Policy(..policy, window_ms:)
}

/// The same limits for a caller that has something better to do than a long
/// wait: another model, or a turn that sleeps until the time.
pub fn holding(policy: Policy, hold_ms: Int) -> Policy {
  Policy(..policy, hold_ms: Some(hold_ms))
}

/// The same limits for a caller that asks another model of the same credential
/// after a refusal for the rate: its answer tells whose limit it is.
pub fn moving_on_limit(policy: Policy) -> Policy {
  Policy(..policy, limit_moves: True)
}

/// The same limits for a caller that never pays twice: only an explicit
/// refusal is repeated, and an abandoned send is not followed.
pub fn refusals_only(policy: Policy) -> Policy {
  Policy(..policy, refusals_only: True)
}

pub fn only_refusals(policy: Policy) -> Bool {
  policy.refusals_only
}

fn moves(policy: Policy, failure: domain.Failure) -> Bool {
  case failure {
    domain.Refused(status:, ..) -> policy.limit_moves && status == 429
    domain.ContextOverflow
    | domain.NotConnected
    | domain.Unproven(..)
    | domain.Lost(_)
    | domain.Unusable(_) -> False
  }
}

fn too_long(policy: Policy, asked_ms: Int) -> Bool {
  case policy.hold_ms {
    Some(hold_ms) -> asked_ms > hold_ms
    None -> False
  }
}

/// The same limits for a single send: the probe of a route that was cooling.
pub fn once(policy: Policy) -> Policy {
  Policy(..policy, max_attempts: 1)
}

/// A send ends within `send_ms`, so an older one without a saved answer is in
/// flight nowhere. The margin covers the save of the answer.
pub fn abandoned_after_ms(policy: Policy) -> Int {
  policy.send_ms + 5000
}

/// A pause that did not fit, a transport error or an abandoned attempt
/// cannot authorize a different model. Only actual refusals count: the last of
/// the series, or one that asks for a wait too long to sit out.
pub fn exhausted(policy: Policy, sends: Int, failure: domain.Failure) -> Bool {
  let held = case asked_ms(failure) {
    Ok(asked) -> too_long(policy, asked)
    Error(UnreadableWait) -> False
  }
  { sends == policy.max_attempts || held } && explicit(failure)
}

pub fn explicit(failure: domain.Failure) -> Bool {
  case failure {
    domain.Refused(status:, wait:) ->
      wait != domain.Unreadable && list.contains(repeatable_statuses, status)
    domain.ContextOverflow
    | domain.NotConnected
    | domain.Unproven(..)
    | domain.Lost(_)
    | domain.Unusable(_) -> False
  }
}

/// Whether the provider may have made, and billed, an answer to the failed
/// send. A refusal for good made none either.
pub fn may_have_answered(failure: domain.Failure) -> Bool {
  case failure {
    domain.NotConnected | domain.ContextOverflow | domain.Unusable(_) -> False
    domain.Refused(status:, ..) -> list.contains(lost_statuses, status)
    domain.Unproven(status:, ..) -> !list.contains(rejected_statuses, status)
    domain.Lost(_) -> True
  }
}

pub fn fits(primary: Policy, spare: Policy, elapsed_ms: Int) -> Bool {
  elapsed_ms + spare.send_ms <= primary.window_ms
}

/// `next` with no more time than `first` has left.
pub fn within(first: Policy, next: Policy, elapsed_ms: Int) -> Policy {
  let left = first.window_ms - elapsed_ms
  Policy(..next, window_ms: int.min(next.window_ms, left))
}

/// `attempt` is the number of the attempt that just failed, counting from 1.
/// `elapsed_ms` is the time since the start of the first send.
pub fn decide(
  policy: Policy,
  attempt: Int,
  elapsed_ms: Int,
  failure: domain.Failure,
) -> Decision {
  use <- bool.guard(when: !repeatable(failure), return: Stop)
  use <- bool.guard(
    when: policy.refusals_only && !explicit(failure),
    return: Stop,
  )
  use <- bool.guard(when: attempt >= policy.max_attempts, return: Stop)
  use <- bool.guard(when: moves(policy, failure), return: Stop)
  case asked_ms(failure) {
    Error(UnreadableWait) -> Stop
    Ok(asked) -> {
      use <- bool.guard(when: too_long(policy, asked), return: Stop)
      let pause = int.max(first_pause(policy.first_pause_ms, attempt), asked)
      case elapsed_ms + pause + policy.send_ms > policy.window_ms {
        True -> Stop
        False -> Repeat(after_ms: pause)
      }
    }
  }
}

/// A timeout, a broken connection or an error page of a busy provider is a
/// temporary failure. An unreadable reply and a stopped turn (`cancelled`) are
/// not.
fn repeatable(failure: domain.Failure) -> Bool {
  case failure {
    domain.NotConnected -> True
    domain.Refused(status:, ..) ->
      list.contains(repeatable_statuses, status)
      || list.contains(lost_statuses, status)
    domain.Unproven(status:, ..) -> list.contains(repeatable_statuses, status)
    domain.Lost(code:) -> code == "timeout" || code == "connection"
    domain.ContextOverflow | domain.Unusable(_) -> False
  }
}

type NoPause {
  UnreadableWait
}

/// What the provider asked to wait. Without an ask our own pause holds;
/// an ask that cannot be read stops the series.
fn asked_ms(failure: domain.Failure) -> Result(Int, NoPause) {
  case failure {
    domain.Refused(wait: domain.AskedMs(ms), ..)
    | domain.Unproven(wait: domain.AskedMs(ms), ..) -> Ok(ms)
    domain.Refused(wait: domain.Unreadable, ..)
    | domain.Unproven(wait: domain.Unreadable, ..) -> Error(UnreadableWait)
    domain.Refused(wait: domain.NotAsked, ..)
    | domain.Unproven(wait: domain.NotAsked, ..)
    | domain.NotConnected -> Ok(0)
    domain.ContextOverflow | domain.Lost(_) | domain.Unusable(_) -> Ok(0)
  }
}

/// The pause grows with every failed attempt: `first * 2^(attempt-1)`.
fn first_pause(first_pause_ms: Int, attempt: Int) -> Int {
  pause_after(first_pause_ms, attempt - 1)
}

fn pause_after(pause: Int, doublings: Int) -> Int {
  case doublings <= 0 {
    True -> pause
    False -> pause_after(pause * 2, doublings - 1)
  }
}

fn check_positive(value: Int, field: String) -> Result(Nil, Invalid) {
  case value > 0 {
    True -> Ok(Nil)
    False -> Error(InvalidField(field: field))
  }
}
