//// Slice: one pass over the chat at a time.

import gleam/result
import mattermost/pass/postgres
import mattermost/ports.{type Failure, type Store}
import pog.{type Connection} as _

/// Runs `pass` unless another hub runs one now. `keep` renews the lease and
/// says whether it is still ours, so ask it before each message. A pass that
/// crashes or stops leaves the lease to run out.
pub fn alone(
  store: Store(Connection),
  holder: String,
  lease_ms: Int,
  pass: fn(fn() -> Bool) -> Nil,
) -> Result(Nil, Failure) {
  use taken <- result.try(postgres.take(store, holder, lease_ms))
  case taken {
    False -> Ok(Nil)
    True -> {
      pass(fn() { postgres.keep(store, holder, lease_ms) == Ok(True) })
      postgres.leave(store, holder)
    }
  }
}
