//// Storage refusal mapping for the silent-engine closer.

import sessions/close_stopped/handler
import sessions/domain
import sessions/ports
import sessions/refusal

pub fn store_errors_stay_typed_test() -> Nil {
  assert handler.store_refusal(ports.StoreUnavailable) == refusal.TryAgain
  assert handler.store_refusal(ports.StoreDefect("x"))
    == refusal.StoreDefect("x")
  assert handler.store_refusal(ports.StoreRefused(domain.UnknownTurn))
    == refusal.StoreDefect("unexpected refusal")
}
