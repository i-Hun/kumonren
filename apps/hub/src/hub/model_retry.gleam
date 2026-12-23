//// How often a refused model request is sent again.

import gleam/result
import models

/// The wait of the engine for one model request is 630 s (`timeout_ms` in
/// `hub_client`). A series of sends must end ten seconds before it, or the
/// engine gives the turn up while the hub is still sleeping between sends.
const model_wait_ms = 620_000

/// ADR-0026 allows no more than three sends of one request after temporary
/// refusals; the pause doubles before every next one.
const retry_attempts_maximum = 3

const retry_pause_ms = 1000

/// The pause is one second before the second send and two before the third; a
/// `Retry-After` longer than that is obeyed. One send may last the model
/// timeout plus the adapter grace, and the series must end inside the wait of
/// the engine.
pub fn policy(timeout_seconds: Int) -> Result(models.Policy, Nil) {
  models.retry_policy(
    max_attempts: retry_attempts_maximum,
    first_pause_ms: retry_pause_ms,
    send_ms: timeout_seconds * 1000 + models.send_grace_ms,
    window_ms: model_wait_ms,
  )
  |> result.replace_error(Nil)
}
