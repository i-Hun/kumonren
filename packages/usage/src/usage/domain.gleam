//// Rules of the usage module. Pure: no database, clock, network or process.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

/// The largest integer that a JSON reader keeps exactly. The columns hold more,
/// but a reply that loses a microdollar is not worth it.
pub const max_micro = 9_007_199_254_740_991

const id_limit = 128

const id_characters =
  "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.:/"

/// A reservation request that passed every rule. Only `request` can build one.
pub opaque type Request {
  Request(
    request_id: String,
    turn_id: String,
    account: String,
    period: String,
    route: String,
    request_digest: String,
    price_version: String,
    maximum_micro: Int,
    turn_limit_micro: Int,
    turn_request_limit: Int,
    shares: List(String),
  )
}

/// What a settled request really cost. Only `measured` can build one.
pub opaque type Measured {
  Measured(
    model_actual: String,
    input_tokens: Int,
    output_tokens: Int,
    cached_input_tokens: Int,
    cache_write_tokens: Int,
    cost_micro: Int,
  )
}

/// What the reservation row holds, for a replay check.
pub type Stored {
  Stored(
    turn_id: String,
    account: String,
    period: String,
    route: String,
    request_digest: String,
    price_version: String,
    maximum_micro: Int,
  )
}

/// The counters of one budget.
pub type Budget {
  Budget(limit_micro: Int, reserved_micro: Int, settled_micro: Int)
}

/// The limit of one share of a request and what its reservations already hold.
pub type Cap {
  Cap(account: String, limit_micro: Int, used_micro: Int)
}

/// The limit of a person or a team in one period.
pub type Limit {
  Limit(account: String, period: String, limit_micro: Int)
}

/// What one turn already uses: its money without the released requests, and its
/// requests without those released before they were sent.
pub type Turn {
  Turn(used_micro: Int, requests: Int)
}

/// What became of a request. `Settled` and `Released` are final.
pub type State {
  Reserved
  Sent
  Settled
  Released
}

/// Why a rule says no.
pub type Refusal {
  /// A value refused before it reached a table. The field is named.
  Invalid(field: String)
  UnknownBudget
  BudgetExhausted
  /// The limit of this person or team has no room for the request.
  LimitReached(account: String)
  TurnLimitReached
  TurnRequestsExhausted
  RequestIdReused
  UnknownRequest
  NotSent
  AlreadySent
  AlreadySettled
  AlreadyReleased
  SettledDifferently
}

/// A decision on a state that already exists: write, or it was written before.
pub type Step {
  Apply
  AlreadyDone
}

/// The rule of `check_identifier` for a request id.
pub fn check_id(value: String) -> Result(Nil, Refusal) {
  check_identifier(value, "request_id")
}

/// An identifier is 1..128 characters from `A-Za-z0-9-_.:/`.
pub fn check_identifier(value: String, field: String) -> Result(Nil, Refusal) {
  case is_id(value) {
    True -> Ok(Nil)
    False -> Error(Invalid(field:))
  }
}

/// A budget limit is 0..max_micro. A limit may be below what is used; the next
/// reservation is then refused.
pub fn check_limit(value: Int) -> Result(Nil, Refusal) {
  case value >= 0 && value <= max_micro {
    True -> Ok(Nil)
    False -> Error(Invalid(field: "limit_micro"))
  }
}

/// Gives the first value that is not valid. Shares are sorted and each counts
/// once.
pub fn request(
  request_id request_id: String,
  turn_id turn_id: String,
  account account: String,
  period period: String,
  route route: String,
  request_digest request_digest: String,
  price_version price_version: String,
  maximum_micro maximum_micro: Int,
  turn_limit_micro turn_limit_micro: Int,
  turn_request_limit turn_request_limit: Int,
  shares shares: List(String),
) -> Result(Request, Refusal) {
  use _ <- result.try(check_identifier(request_id, "request_id"))
  use _ <- result.try(check_identifier(turn_id, "turn_id"))
  use _ <- result.try(check_identifier(account, "account"))
  use _ <- result.try(check_identifier(period, "period"))
  use _ <- result.try(check_identifier(route, "route"))
  use _ <- result.try(check_identifier(request_digest, "request_digest"))
  use _ <- result.try(check_identifier(price_version, "price_version"))
  use _ <- result.try(check_amount(maximum_micro, 0, "maximum_micro"))
  use _ <- result.try(check_amount(turn_limit_micro, 0, "turn_limit_micro"))
  use _ <- result.try(check_amount(turn_request_limit, 1, "turn_request_limit"))
  use _ <- result.try(list.try_each(shares, check_identifier(_, "share")))
  Ok(Request(
    request_id:,
    turn_id:,
    account:,
    period:,
    route:,
    request_digest:,
    price_version:,
    maximum_micro:,
    turn_limit_micro:,
    turn_request_limit:,
    shares: shares |> list.unique |> list.sort(string.compare),
  ))
}

/// Each once, in the order in which their totals are locked.
pub fn shares(request: Request) -> List(String) {
  request.shares
}

/// The key of the reservation: a repeat with the same content holds nothing
/// twice.
pub fn request_id(request: Request) -> String {
  request.request_id
}

/// The turn whose limits the request counts against.
pub fn turn_id(request: Request) -> String {
  request.turn_id
}

/// The account whose budget pays. The limits of people and teams are in
/// `shares`.
pub fn account(request: Request) -> String {
  request.account
}

/// The budget and the limits of `shares` are those of this period.
pub fn period(request: Request) -> String {
  request.period
}

/// Names the model that was asked for.
pub fn route(request: Request) -> String {
  request.route
}

/// Tells a repeat from another request under the same id.
pub fn request_digest(request: Request) -> String {
  request.request_digest
}

/// Kept, so that an old charge can be explained.
pub fn price_version(request: Request) -> String {
  request.price_version
}

/// What is held until the price is known.
pub fn maximum_micro(request: Request) -> Int {
  request.maximum_micro
}

/// The most that all requests of the turn may cost.
pub fn turn_limit_micro(request: Request) -> Int {
  request.turn_limit_micro
}

/// The most requests that the turn may make.
pub fn turn_request_limit(request: Request) -> Int {
  request.turn_request_limit
}

/// A settlement that passed every rule. Input tokens are above zero, so a paid
/// request cannot turn out free. The cached and the written tokens are parts of
/// the input.
pub fn measured(
  model_actual model_actual: String,
  input_tokens input_tokens: Int,
  output_tokens output_tokens: Int,
  cached_input_tokens cached_input_tokens: Int,
  cache_write_tokens cache_write_tokens: Int,
  cost_micro cost_micro: Int,
) -> Result(Measured, Refusal) {
  use _ <- result.try(check_identifier(model_actual, "model_actual"))
  use _ <- result.try(check_amount(input_tokens, 1, "input_tokens"))
  use _ <- result.try(check_amount(output_tokens, 0, "output_tokens"))
  use _ <- result.try(check_amount(
    cached_input_tokens,
    0,
    "cached_input_tokens",
  ))
  use _ <- result.try(check_amount(cache_write_tokens, 0, "cache_write_tokens"))
  use <- bool.guard(
    when: cached_input_tokens + cache_write_tokens > input_tokens,
    return: Error(Invalid(field: "cached_input_tokens")),
  )
  use _ <- result.try(check_amount(cost_micro, 0, "cost_micro"))
  Ok(Measured(
    model_actual:,
    input_tokens:,
    output_tokens:,
    cached_input_tokens:,
    cache_write_tokens:,
    cost_micro:,
  ))
}

/// The model that answered, which may be another than the one asked.
pub fn model_actual(measured: Measured) -> String {
  measured.model_actual
}

/// At least 1.
pub fn input_tokens(measured: Measured) -> Int {
  measured.input_tokens
}

/// May be 0.
pub fn output_tokens(measured: Measured) -> Int {
  measured.output_tokens
}

pub fn cached_input_tokens(measured: Measured) -> Int {
  measured.cached_input_tokens
}

pub fn cache_write_tokens(measured: Measured) -> Int {
  measured.cache_write_tokens
}

/// The price in microdollars, 0 for a free model. It may be above the maximum
/// that was held.
pub fn cost_micro(measured: Measured) -> Int {
  measured.cost_micro
}

/// A stored text that names no state.
pub type UnknownState {
  UnknownState(text: String)
}

/// The word has to be exactly one that the table allows.
pub fn state_from_text(text: String) -> Result(State, UnknownState) {
  case text {
    "reserved" -> Ok(Reserved)
    "sent" -> Ok(Sent)
    "settled" -> Ok(Settled)
    "released" -> Ok(Released)
    _ -> Error(UnknownState(text))
  }
}

/// A replay changes nothing when every field but the limits of the turn and
/// the state is equal. The state may have moved on since the first call.
pub fn matches(request: Request, stored: Stored) -> Bool {
  request.turn_id == stored.turn_id
  && request.account == stored.account
  && request.period == stored.period
  && request.route == stored.route
  && request.request_digest == stored.request_digest
  && request.price_version == stored.price_version
  && request.maximum_micro == stored.maximum_micro
}

/// A stored reservation may stay only if it fits under every cap, in order, and
/// under both limits of the turn. The caps count it already, the turn does not.
pub fn admit(
  caps: List(Cap),
  turn: Turn,
  request: Request,
  payer_headroom_micro payer_headroom_micro: Int,
) -> Result(Nil, Refusal) {
  use _ <- result.try(
    list.try_each(caps, fn(cap) {
      case cap.limit_micro - cap.used_micro < payer_headroom_micro {
        True -> Error(LimitReached(cap.account))
        False -> Ok(Nil)
      }
    }),
  )
  use <- bool.guard(
    when: turn.used_micro + request.maximum_micro > request.turn_limit_micro,
    return: Error(TurnLimitReached),
  )
  use <- bool.guard(
    when: turn.requests >= request.turn_request_limit,
    return: Error(TurnRequestsExhausted),
  )
  Ok(Nil)
}

/// The budget is checked last and still named first when it refuses too. For a
/// reused id only an unknown budget is named first: it is no question of money.
pub fn first_refusal(
  budget: Option(Budget),
  request: Request,
  found: Refusal,
  payer_headroom_micro payer_headroom_micro: Int,
) -> Refusal {
  case budget {
    None -> UnknownBudget
    Some(Budget(limit_micro:, reserved_micro:, settled_micro:)) ->
      case
        reserved_micro
        + settled_micro
        + request.maximum_micro
        + payer_headroom_micro
        > limit_micro
      {
        True if found != RequestIdReused -> BudgetExhausted
        _ -> found
      }
  }
}

/// The permission to send succeeds exactly once: a repeat could pay twice.
pub fn mark_sent(state: State) -> Result(Nil, Refusal) {
  case state {
    Reserved -> Ok(Nil)
    Sent -> Error(AlreadySent)
    Settled -> Error(AlreadySettled)
    Released -> Error(AlreadyReleased)
  }
}

/// A sent request may cost money, so only `refund` returns it.
pub fn release(state: State) -> Result(Step, Refusal) {
  case state {
    Reserved -> Ok(Apply)
    Sent -> Error(AlreadySent)
    Settled -> Error(AlreadySettled)
    Released -> Ok(AlreadyDone)
  }
}

/// For a sent request that its provider surely did not bill.
pub fn refund(state: State) -> Result(Step, Refusal) {
  case state {
    Sent -> Ok(Apply)
    Reserved -> Error(NotSent)
    Settled -> Error(AlreadySettled)
    Released -> Ok(AlreadyDone)
  }
}

/// A repeat has to bring the same numbers.
pub fn settle(
  state: State,
  earlier: Option(Measured),
  measured: Measured,
) -> Result(Step, Refusal) {
  case state {
    Sent -> Ok(Apply)
    Reserved -> Error(NotSent)
    Released -> Error(AlreadyReleased)
    Settled ->
      case earlier == Some(measured) {
        True -> Ok(AlreadyDone)
        False -> Error(SettledDifferently)
      }
  }
}

fn check_amount(value: Int, least: Int, field: String) -> Result(Nil, Refusal) {
  case value >= least && value <= max_micro {
    True -> Ok(Nil)
    False -> Error(Invalid(field:))
  }
}

fn is_id(value: String) -> Bool {
  let characters = string.to_graphemes(value)
  let length = list.length(characters)
  length > 0
  && length <= id_limit
  && list.all(characters, string.contains(id_characters, _))
}
