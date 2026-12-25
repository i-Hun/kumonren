//// The PostgreSQL adapters of the slices, as one store.

import approvals/cancel/postgres as cancel
import approvals/decide/postgres as decide
import approvals/ports
import approvals/request/postgres as request
import approvals/send/postgres as send
import approvals/use_once/postgres as use_once
import gleam/result
import pog

/// Each step is a transaction of its own.
pub fn postgres(db: pog.Connection) -> ports.Store {
  ports.Store(
    request: fn(asked) { request.request(db, asked) },
    decide: fn(answer) { decide.decide(db, answer) },
    use_once: fn(request_id, action) {
      use_once.use_once(db, request_id, action)
    },
    cancel: fn(request_id, turn_id) { cancel.cancel(db, request_id, turn_id) },
  )
}

/// An answer is stored in the open transaction of the caller.
pub fn deciding(tx: pog.Connection) -> ports.Store {
  ports.Store(..postgres(tx), decide: decide.within(tx, _))
}

/// Whoever uses a yes writes the record of this send with it, in the open
/// transaction of the caller.
pub fn sending(
  tx: pog.Connection,
  turn_id: String,
  call_id: String,
) -> ports.Store {
  ports.Store(..postgres(tx), use_once: fn(id, action) {
    use _ <- result.try(use_once.within(tx, id, action))
    send.insert(tx, id, call_id, turn_id)
  })
}

/// Whoever uses a yes gives one to each of these calls, in the open transaction
/// of the caller.
pub fn allowing(
  tx: pog.Connection,
  turn_id: String,
  calls: List(#(String, String, String)),
) -> ports.Store {
  ports.Store(..postgres(tx), use_once: fn(id, action) {
    use _ <- result.try(use_once.within(tx, id, action))
    send.allow_calls(tx, id, turn_id, calls)
  })
}
