//// How often a refused model request is sent again.

import model_routes
import models

/// The wait of the engine for one model request is 630 s (`timeout_ms` in
/// `hub_client`). A series of sends must end ten seconds before it, or the
/// engine gives the turn up while the hub is still sleeping between sends.
pub const model_wait_ms = 620_000

/// The wait for a model request of a turn: the engine waits 1830 s for it
/// (`model_timeout_ms` in `model_calls`), enough for three sends of the longest
/// model timeout with their pauses.
pub const turn_wait_ms = 1_820_000

/// The longest `Retry-After` that a turn sits out between two sends. A longer
/// one goes to a backup model, or the turn sleeps until the time.
pub const hold_ms = 10_000

/// Allow no more than three sends of one request after temporary
/// refusals; the pause doubles before every next one.
const retry_attempts_maximum = 3

const retry_pause_ms = 1000

/// The same repeats for a model request of a turn.
pub fn of_turn(policy: models.Policy) -> models.Policy {
  model_routes.waiting(policy, turn_wait_ms) |> holding
}

/// For a request that may move to a backup model.
pub fn holding(policy: models.Policy) -> models.Policy {
  model_routes.holding(policy, hold_ms)
}

/// The pause is one second before the second send and two before the third; a
/// `Retry-After` longer than that is obeyed. One send may last the model
/// timeout plus the adapter grace, and the series must end inside the wait of
/// the engine.
pub fn policy(timeout_seconds: Int) -> Result(models.Policy, models.Invalid) {
  models.retry_policy(
    max_attempts: retry_attempts_maximum,
    first_pause_ms: retry_pause_ms,
    send_ms: timeout_seconds * 1000 + models.send_grace_ms,
    window_ms: model_wait_ms,
  )
}
