//// Validation and read refusal mapping. No database needed.

import sessions
import sessions/domain
import sessions/ports
import sessions/read_session/handler
import sessions/refusal
import sessions/support

pub fn unknown_session_is_refused_test() -> Nil {
  assert handler.store_refusal(ports.StoreRefused(domain.UnknownSession))
    == refusal.UnknownSession
}

pub fn store_errors_stay_typed_test() -> Nil {
  assert handler.store_refusal(ports.StoreUnavailable) == refusal.TryAgain
  assert handler.store_refusal(ports.StoreDefect("x"))
    == refusal.StoreDefect("x")
}

pub fn invalid_input_never_reaches_the_store_test() -> Nil {
  let store = sessions.postgres_turns(support.offline())
  let refused = fn(session_id) {
    let assert Error(refusal.Rejected(invalid)) =
      handler.handle(store, handler.Command(session_id:))
    invalid
  }
  assert refused("") == domain.InvalidSessionId
  assert refused("a b") == domain.InvalidSessionId
}
