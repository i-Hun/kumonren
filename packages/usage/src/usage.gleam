//// Public entry of the usage module. Slices use the types in `usage/domain`.

import gleam/list
import gleam/option.{type Option}
import gleam/result
import pog
import storage
import usage/domain
import usage/find_drift/postgres as find_drift_postgres
import usage/mark_sent/handler as mark_sent_handler
import usage/mark_sent/postgres as mark_sent_postgres
import usage/read_account/postgres as read_account_postgres
import usage/read_budget/postgres as read_budget_postgres
import usage/read_limits/postgres as read_limits_postgres
import usage/read_spend/postgres as read_spend_postgres
import usage/read_turn_cost/postgres as read_turn_cost_postgres
import usage/read_turn_used/postgres as read_turn_used_postgres
import usage/read_unsent/postgres as read_unsent_postgres
import usage/read_unsettled/postgres as read_unsettled_postgres
import usage/records
import usage/release/handler as release_handler
import usage/reserve/handler as reserve_handler
import usage/reserve/postgres as reserve_postgres
import usage/set_budget/handler as set_budget_handler
import usage/set_limit/handler as set_limit_handler
import usage/settle/handler as settle_handler
import usage/store

/// Why nothing was written or permitted.
pub type Refusal {
  /// A value refused before it reached a table. The field is named.
  Invalid(field: String)
  UnknownBudget
  BudgetExhausted
  /// The limit of this person or team has no room for the request.
  LimitReached(account: String)
  TurnLimitReached
  /// The turn has no model request left.
  TurnRequestsExhausted
  RequestIdReused
  UnknownRequest
  NotSent
  AlreadySent
  AlreadySettled
  AlreadyReleased
  SettledDifferently
  TryAgain
  Failed(detail: String)
}

/// A step that was written now, or was already written.
pub type Outcome {
  Done
  Repeated
}

/// Database routes for this module; other packages only pass it on.
pub type Store =
  store.Store

/// An account in a period; `reserved_micro` is held for unpriced requests.
pub type Budget {
  Budget(limit_micro: Int, reserved_micro: Int, settled_micro: Int)
}

/// What one turn cost. `held_micro` sums the maximums of unpriced requests.
pub type TurnCost {
  TurnCost(settled_micro: Int, held_micro: Int)
}

/// The limit of a person or a team in one period.
pub type Limit {
  Limit(account: String, period: String, limit_micro: Int)
}

/// What the spend is grouped by.
pub type SpendBy {
  ByAccount
  ByModel
  ByTurn
}

/// The sent and settled requests under one key. `unsettled_micro` is the
/// maximums of the sent ones; it is never added to the settled money.
pub type Spend {
  Spend(key: String, requests: Int, settled_micro: Int, unsettled_micro: Int)
}

/// A request that is still running, or whose outcome is unknown.
pub type Unsettled =
  records.Unsettled

/// A counter that is not explained by its records.
pub type Drift {
  Drift(
    account: String,
    period: String,
    settled_micro: Int,
    charged_micro: Int,
    reserved_micro: Int,
    held_micro: Int,
    /// Requests that are settled without a charge, or charged without being
    /// settled.
    mismatched_requests: Int,
  )
  /// A share whose kept total is not what its reservations count.
  ShareDrift(
    account: String,
    period: String,
    used_micro: Int,
    counted_micro: Int,
  )
}

/// The account of a limit on everything the installation spends. A request
/// counts for it while it has a limit.
pub const installation = reserve_postgres.installation

/// The budgets in the database of the hub; each step is its own transaction.
pub const postgres = store.postgres

/// Whether this request id was ever reserved, in any state.
pub const has_reservation = reserve_postgres.has_reservation

pub const reservation = reserve_postgres.reservation

pub const series_reservations = reserve_postgres.series_reservations

pub type Sent =
  reserve_postgres.Sent

/// For commands of the operator: their settlement is also in the action log.
pub const by_operator = store.by_operator

/// Share the reservation lock when changing how much a turn must leave free.
pub const lock_turn = reserve_postgres.lock_turn

pub type Headroom =
  store.Headroom

/// Only admission joins the caller's transaction; reserve may defer the disk wait.
pub const admission_in = store.admission_in

pub const admission_with_headroom_in = store.admission_with_headroom_in

/// Sets a limit in the transaction of the caller, who writes the action log.
pub fn limits_in(store: Store, transaction: pog.Connection) -> Store {
  store.limits_in(store, transaction)
}

/// The largest supported amount, in microdollars.
pub const max_micro = domain.max_micro

/// Creates the budget or changes its limit. What is spent stays.
pub fn set_budget(
  store: Store,
  account account: String,
  period period: String,
  limit_micro limit_micro: Int,
) -> Result(Nil, Refusal) {
  set_budget_handler.Command(account:, period:, limit_micro:)
  |> set_budget_handler.handle(store.database(store), _)
  |> result.map_error(store_error_to_refusal)
}

/// Sets the limit of a person or a team; `None` removes it.
pub fn set_limit(
  store: Store,
  account account: String,
  period period: String,
  limit_micro limit_micro: Option(Int),
) -> Result(Nil, Refusal) {
  set_limit_handler.Command(account:, period:, limit_micro:)
  |> set_limit_handler.handle(store, _)
  |> result.map_error(store_error_to_refusal)
}

/// `Repeated`: the request is known; `mark_sent` decides if money is held.
pub fn reserve(
  store: Store,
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
) -> Result(Outcome, Refusal) {
  reserve_handler.Command(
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
    shares:,
  )
  |> reserve_handler.handle(store, _)
  |> result.map(outcome)
  |> result.map_error(store_error_to_refusal)
}

/// Only `Ok(Nil)` permits sending. After `TryAgain` a repeat may answer
/// `AlreadySent`: then the outcome is unknown and the provider is not called.
pub fn mark_sent(
  store: Store,
  request_id request_id: String,
) -> Result(Nil, Refusal) {
  mark_sent_handler.handle(store, mark_sent_handler.Command(request_id:))
  |> result.map_error(store_error_to_refusal)
}

/// Milliseconds since the request was sent, by the clock of the database. A
/// row without the time of its send counts from its reservation.
pub fn sent_age_ms(
  store: Store,
  request_id request_id: String,
) -> Result(Int, Refusal) {
  mark_sent_postgres.sent_age_ms(store.database(store), request_id)
  |> result.map_error(store_error_to_refusal)
}

/// Replaces the held maximum by the real price. The same numbers again are
/// `Repeated`, others `SettledDifferently`.
pub fn settle(
  store: Store,
  request_id request_id: String,
  model_actual model_actual: String,
  input_tokens input_tokens: Int,
  output_tokens output_tokens: Int,
  cached_input_tokens cached_input_tokens: Int,
  cache_write_tokens cache_write_tokens: Int,
  cost_micro cost_micro: Int,
) -> Result(Outcome, Refusal) {
  settle_handler.Command(
    request_id:,
    model_actual:,
    input_tokens:,
    output_tokens:,
    cached_input_tokens:,
    cache_write_tokens:,
    cost_micro:,
  )
  |> settle_handler.handle(store.pool(store), _)
  |> result.map(outcome)
  |> result.map_error(store_error_to_refusal)
}

/// Gives the money back. Only a request that was not sent can be released.
pub fn release(
  store: Store,
  request_id request_id: String,
) -> Result(Outcome, Refusal) {
  release_handler.Release(request_id:)
  |> release_handler.handle(store.database(store), _)
  |> result.map(outcome)
  |> result.map_error(store_error_to_refusal)
}

/// Gives back the money of a sent request that its provider surely did not
/// bill; `code` says why. The turn has still made the request.
pub fn refund(
  store: Store,
  request_id request_id: String,
  code code: String,
) -> Result(Outcome, Refusal) {
  release_handler.Refund(request_id:, code:)
  |> release_handler.handle(store.database(store), _)
  |> result.map(outcome)
  |> result.map_error(store_error_to_refusal)
}

/// Budgets and shares whose counters are not explained by their records. Empty
/// is healthy.
pub fn drift(database: pog.Connection) -> Result(List(Drift), storage.Failure) {
  find_drift_postgres.drift(database, Drift, ShareDrift)
}

/// `None` when nobody has set a budget for this period.
pub fn budget(
  database: pog.Connection,
  account account: String,
  period period: String,
) -> Result(Option(Budget), storage.Failure) {
  use found <- result.map(read_budget_postgres.budget(database, account, period))
  use domain.Budget(limit_micro:, reserved_micro:, settled_micro:) <- option.map(
    found,
  )
  Budget(limit_micro:, reserved_micro:, settled_micro:)
}

/// Whether budget or limit (`shares`, installation) is used up; or no budget.
pub fn exhausted(
  database: pog.Connection,
  account account: String,
  period period: String,
  shares shares: List(String),
) -> Result(Bool, storage.Failure) {
  read_budget_postgres.exhausted(database, account, period, shares)
}

/// What these turns cost. Turns without requests cost nothing and are omitted.
pub fn turn_costs(
  database: pog.Connection,
  turn_ids: List(String),
) -> Result(List(#(String, TurnCost)), storage.Failure) {
  read_turn_cost_postgres.turn_costs(database, turn_ids, TurnCost)
}

/// `#(micro, requests)` of a turn, counted like its limits, without one request.
pub const turn_used = read_turn_used_postgres.turn_used

/// `#(micro, requests)` strictly before this reservation in the same turn.
pub const before_request = read_turn_used_postgres.before_request

pub type Attempt =
  records.Attempt

/// The request and its slash retries in reservation order, within one turn.
pub const attempts = read_turn_used_postgres.attempts

/// The largest reservation of a request that the turn made itself.
pub const largest_own_request = read_turn_used_postgres.largest_own_request

/// Every limit of a person or a team.
pub fn limits(
  database: pog.Connection,
) -> Result(List(Limit), storage.Failure) {
  use rows <- result.map(read_limits_postgres.limits(database))
  list.map(rows, fn(row) { Limit(row.account, row.period, row.limit_micro) })
}

/// `#(account, limit_micro, used_micro)` of those of these that have a limit.
pub const used = read_limits_postgres.used

/// `#(limit_micro, settled_micro, held_micro)` of one account.
pub const account_spend = read_account_postgres.account

/// Settled and sent requests; by account, one without shares is `not recorded`.
pub fn spend(
  database: pog.Connection,
  by: SpendBy,
) -> Result(List(Spend), storage.Failure) {
  let rows = case by {
    ByAccount -> read_spend_postgres.by_account(database)
    ByModel -> read_spend_postgres.by_model(database)
    ByTurn -> read_spend_postgres.by_turn(database)
  }
  use rows <- result.map(rows)
  use row <- list.map(rows)
  Spend(row.key, row.requests, row.settled_micro, row.unsettled_micro)
}

/// Requests that hold money and were not sent for this long, oldest first.
/// `release` returns the money of each.
pub const unsent = read_unsent_postgres.unsent

/// Every sent request that is neither settled nor refunded, oldest first.
pub const unsettled = read_unsettled_postgres.unsettled

fn outcome(step: domain.Step) -> Outcome {
  case step {
    domain.Apply -> Done
    domain.AlreadyDone -> Repeated
  }
}

fn store_error_to_refusal(error: store.StoreError) -> Refusal {
  case error {
    store.Refused(refusal) -> refused(refusal)
    store.StoreUnavailable -> TryAgain
    store.StoreDefect(detail:) -> Failed(detail:)
  }
}

fn refused(refusal: domain.Refusal) -> Refusal {
  case refusal {
    domain.Invalid(field:) -> Invalid(field:)
    domain.UnknownBudget -> UnknownBudget
    domain.BudgetExhausted -> BudgetExhausted
    domain.LimitReached(account:) -> LimitReached(account:)
    domain.TurnLimitReached -> TurnLimitReached
    domain.TurnRequestsExhausted -> TurnRequestsExhausted
    domain.RequestIdReused -> RequestIdReused
    domain.UnknownRequest -> UnknownRequest
    domain.NotSent -> NotSent
    domain.AlreadySent -> AlreadySent
    domain.AlreadySettled -> AlreadySettled
    domain.AlreadyReleased -> AlreadyReleased
    domain.SettledDifferently -> SettledDifferently
  }
}
