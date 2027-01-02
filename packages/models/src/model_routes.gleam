//// What a chain of fallback routes needs beside `models.complete`: durable
//// state and wrappers that keep the handler's money rules unchanged.

import gleam/bool
import gleam/erlang/process
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import models/complete/retry
import models/complete/series
import models/domain
import models/input
import models/ports
import models/route/postgres
import pog
import storage
import usage

pub type Reset =
  postgres.Reset

pub type Skip =
  postgres.Skip

pub const skip = postgres.Skip

pub const is_refused = postgres.is_refused

pub const touched = postgres.touched

pub const cool = postgres.cool

pub const cooling = postgres.cooling

pub const cooled = postgres.cooled

pub const soonest = postgres.soonest

pub const warmed = postgres.warmed

pub const park = postgres.park

pub const parked = postgres.parked

pub const park_for_money = postgres.park_for_money

pub const money_wait = postgres.money_wait

pub const end_money_waits = postgres.end_money_waits

pub const unpark = postgres.unpark

pub const record_skip = postgres.skip

pub const skips = postgres.skips

pub const forget_marks = postgres.forget_marks

/// The wait after a refusal that did not name one, and after no connection.
const default_cooldown_ms = 60_000

const unreachable_cooldown_ms = 30_000

const cooldown_minimum_ms = 1000

const cooldown_maximum_ms = 86_400_000

/// A send that certainly made no answer: the route may be passed over.
pub type Refused {
  /// Rate or quota limit, of the model or of its whole credential.
  QuotaRefused(cooldown_ms: Int)
  /// The model or its server is unavailable.
  RouteRefused(cooldown_ms: Int)
}

fn classify(failure: domain.Failure) -> Option(Refused) {
  case failure, retry.explicit(failure) {
    domain.Refused(status: 429, wait:), True ->
      Some(QuotaRefused(cooldown(wait)))
    domain.Refused(wait:, ..), True -> Some(RouteRefused(cooldown(wait)))
    domain.NotConnected, _ -> Some(RouteRefused(unreachable_cooldown_ms))
    domain.Refused(..), False
    | domain.ContextOverflow, _
    | domain.Unproven(..), _
    | domain.Lost(_), _
    | domain.Unusable(_), _
    -> None
  }
}

fn cooldown(wait: domain.Wait) -> Int {
  case wait {
    domain.AskedMs(ms) if ms < cooldown_minimum_ms -> cooldown_minimum_ms
    domain.AskedMs(ms) if ms > cooldown_maximum_ms -> cooldown_maximum_ms
    domain.AskedMs(ms) -> ms
    domain.NotAsked | domain.Unreadable -> default_cooldown_ms
  }
}

/// Reports how the last send of a route ended and remembers every refused id.
/// A refusal after shown text is turned into an unknown outcome, so nothing
/// else is sent and the person does not get the answer twice.
pub fn observed(
  provider: ports.Provider,
  db: pog.Connection,
) -> #(ports.Provider, fn() -> Option(Refused)) {
  let report = process.new_subject()
  let watched =
    ports.Provider(send: fn(request) {
      let shown = process.new_subject()
      let show =
        option.map(request.show, fn(show) {
          fn(text) {
            case text {
              "" -> Nil
              _ -> process.send(shown, Nil)
            }
            show(text)
          }
        })
      let answer = provider.send(ports.Request(..request, show:))
      case answer {
        Ok(_) -> {
          process.send(report, None)
          answer
        }
        Error(ports.Interrupted(failure)) ->
          case classify(failure), process.receive(shown, 0) {
            Some(_), Ok(Nil) -> {
              process.send(report, None)
              Error(ports.Interrupted(domain.Lost("partial_reply")))
            }
            refused, _ -> {
              process.send(report, refused)
              // An unwritten mark only costs a wait for abandonment.
              case refused {
                Some(_) -> {
                  let _ = postgres.mark_refused(db, request.request_id)
                  Nil
                }
                None -> Nil
              }
              answer
            }
          }
      }
    })
  #(watched, fn() { last(report, None) })
}

fn last(
  report: process.Subject(Option(Refused)),
  found: Option(Refused),
) -> Option(Refused) {
  case process.receive(report, 0) {
    Ok(next) -> last(report, next)
    Error(Nil) -> found
  }
}

/// A repeat of a refused send finds its mark and goes on to the next id, as for
/// a reservation whose money was returned.
pub fn passing_refused(meter: ports.Meter, db: pog.Connection) -> ports.Meter {
  ports.Meter(..meter, mark_sent: fn(id, in_time) {
    case postgres.is_refused(db, id) {
      Ok(True) -> Error(ports.AlreadyReleased)
      Ok(False) -> meter.mark_sent(id, in_time)
      Error(_) -> Error(ports.MeterUnavailable)
    }
  })
}

/// The id of a route in its chain: 0 is the primary.
pub fn route_id(request_id: String, position: Int) -> String {
  case position {
    0 -> request_id
    _ -> series.route_id(request_id, position)
  }
}

/// The places of a chain that a model can hold under one request id.
pub const slots = [0, ..series.numbers]

/// Every send id of the series in one place.
pub fn send_ids(request_id: String, slot: Int) -> List(String) {
  list.map(series.numbers, series.attempt_id(route_id(request_id, slot), _))
}

/// Whether a send of the route may have made an answer: it was reserved, not
/// refused, and its money did not return. Such a route owns the request and is
/// never passed over.
pub fn claimed(
  db: pog.Connection,
  route_id: String,
) -> Result(Bool, storage.Failure) {
  claimed_from(db, route_id, 1)
}

fn claimed_from(
  db: pog.Connection,
  route_id: String,
  number: Int,
) -> Result(Bool, storage.Failure) {
  let id = series.attempt_id(route_id, number)
  use found <- result.try(usage.series_reservations(db, [id]))
  use <- bool.guard(found == [], Ok(False))
  use refused <- result.try(postgres.is_refused(db, id))
  let returned = list.any(found, fn(sent) { sent.state == "released" })
  case refused || returned {
    True -> claimed_from(db, route_id, number + 1)
    False -> Ok(True)
  }
}

/// The send ids of backups as a pattern of PostgreSQL, for a query.
pub const backup_ids = "/spare(-|/|$)"

/// The logical request behind a send id of a backup, `None` for the primary.
pub fn backup_of(send_id: String) -> Option(String) {
  let #(before, after) =
    list.split_while(string.split(send_id, "/"), fn(part) {
      part != "spare" && !string.starts_with(part, "spare-")
    })
  case after {
    [] -> None
    _ -> Some(string.join(before, "/"))
  }
}

/// Why a route cannot take this input, whatever its quota says.
pub type Unfit {
  TooLarge
  NoImages
}

pub fn unfit(
  route: domain.Route,
  input_tokens: Int,
  text: String,
) -> Option(Unfit) {
  let images = case input.parse(text) {
    Ok(asked) -> list.length(input.images(input.content(asked)))
    Error(_) -> 0
  }
  case images > 0 && domain.image_tokens(route) == 0 {
    True -> Some(NoImages)
    False ->
      case domain.maximum_input(route, text, images) > input_tokens {
        True -> Some(TooLarge)
        False -> None
      }
  }
}

/// The most one admissible request can reserve: `input_tokens` is the bound
/// used by `unfit`, already including template and image tokens.
pub fn maximum_admissible_micro(route: domain.Route, input_tokens: Int) -> Int {
  domain.maximum_for_input_tokens(route, input_tokens)
}

/// The same limits for a single send.
pub fn once(policy: retry.Policy) -> retry.Policy {
  retry.once(policy)
}

/// The same limits for a caller that sends again only after an explicit
/// refusal.
pub fn refusals_only(policy: retry.Policy) -> retry.Policy {
  retry.refusals_only(policy)
}

/// The same limits for a caller that waits `window_ms`.
pub fn waiting(policy: retry.Policy, window_ms: Int) -> retry.Policy {
  retry.waiting(policy, window_ms)
}

/// The limits of the next route inside what is left of the first one's window.
pub fn within(
  first: retry.Policy,
  next: retry.Policy,
  elapsed_ms: Int,
) -> retry.Policy {
  retry.within(first, next, elapsed_ms)
}

/// The same limits for a caller that does not sit out a wait longer than
/// `hold_ms`.
pub fn holding(policy: retry.Policy, hold_ms: Int) -> retry.Policy {
  retry.holding(policy, hold_ms)
}

/// The same limits for a caller that asks another model after a 429.
pub fn moving_on_limit(policy: retry.Policy) -> retry.Policy {
  retry.moving_on_limit(policy)
}

/// Whether this send has a saved answer.
pub fn is_answered(
  answers: ports.Answers,
  send_id: String,
) -> Result(Bool, storage.Failure) {
  case answers.find(send_id) {
    Ok(saved) -> Ok(option.is_some(saved))
    Error(ports.AnswersUnavailable) -> Error(storage.Unavailable)
    Error(ports.AnswersFailed(detail:)) -> Error(storage.Defect(detail))
  }
}

/// What the failed sends of one request left behind.
pub type Failed {
  Failed(
    /// How long the last send was asked to wait, if it failed and was, also
    /// by a reply that proves no refusal.
    asked_ms: Option(Int),
    /// The sends that certainly made no answer.
    refused: List(String),
    /// Whether another one may have.
    open: Bool,
  )
}

/// Notes how the sends of a provider fail. Read it in the process that wrapped
/// the provider.
pub fn noted() -> #(fn(ports.Provider) -> ports.Provider, fn() -> Failed) {
  let report = process.new_subject()
  let watched = fn(provider: ports.Provider) {
    ports.Provider(send: fn(request) {
      let answer = provider.send(request)
      case answer {
        Ok(_) -> Nil
        Error(ports.Interrupted(failure)) ->
          process.send(report, #(request.request_id, failure))
      }
      answer
    })
  }
  #(watched, fn() { failed(report, Failed(None, [], False)) })
}

fn failed(
  report: process.Subject(#(String, domain.Failure)),
  found: Failed,
) -> Failed {
  case process.receive(report, 0) {
    Error(Nil) -> found
    Ok(#(id, failure)) -> {
      let asked_ms = case failure {
        domain.Refused(wait: domain.AskedMs(ms), ..)
        | domain.Unproven(wait: domain.AskedMs(ms), ..) -> Some(ms)
        domain.Refused(..)
        | domain.Unproven(..)
        | domain.NotConnected
        | domain.ContextOverflow
        | domain.Lost(_)
        | domain.Unusable(_) -> None
      }
      let next = case retry.may_have_answered(failure) {
        False -> Failed(..found, asked_ms:, refused: [id, ..found.refused])
        True -> Failed(..found, asked_ms:, open: True)
      }
      failed(report, next)
    }
  }
}

/// Keeps refused sends to be passed over, by `passing_refused`.
pub fn mark_refused(
  db: pog.Connection,
  ids: List(String),
) -> Result(Nil, storage.Failure) {
  list.try_each(ids, postgres.mark_refused(db, _))
}

/// A send without an answer this long ago is given up.
pub fn abandoned_after_ms(policy: retry.Policy) -> Int {
  retry.abandoned_after_ms(policy)
}

/// Whether one more send of the next route ends inside the first one's window.
pub fn fits(first: retry.Policy, next: retry.Policy, elapsed_ms: Int) -> Bool {
  retry.fits(first, next, elapsed_ms)
}
