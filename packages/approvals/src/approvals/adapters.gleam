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
pub fn postgres(database: pog.Connection) -> ports.Store {
  ports.Store(
    request: fn(asked) { request.request(database, asked) },
    decide: fn(answer) { decide.decide(database, answer) },
    use_once: fn(request_id, action) {
      use_once.use_once(database, request_id, action)
    },
    cancel: fn(request_id, turn_id) {
      cancel.cancel(database, request_id, turn_id)
    },
  )
}

/// A caller may bind a question to a live claim in its own transaction.
pub fn requesting(transaction: pog.Connection) -> ports.Store {
  ports.Store(..postgres(transaction), request: request.within(transaction, _))
}

/// An answer is stored in the open transaction of the caller.
pub fn deciding(transaction: pog.Connection) -> ports.Store {
  ports.Store(..postgres(transaction), decide: decide.within(transaction, _))
}

/// A private yes additionally checks a proof under the same request lock.
pub fn reviewing(transaction: pog.Connection, proof: String) -> ports.Store {
  ports.Store(..deciding(transaction), decide: decide.reviewed(
    transaction,
    _,
    proof,
  ))
}

/// Whoever uses a yes writes the record of this send with it, in the open
/// transaction of the caller.
pub fn sending(
  transaction: pog.Connection,
  turn_id: String,
  call_id: String,
) -> ports.Store {
  ports.Store(..postgres(transaction), use_once: fn(id, action) {
    use _ <- result.try(use_once.within(transaction, id, action))
    send.insert(transaction, id, call_id, turn_id)
  })
}

/// Whoever uses a yes gives one to each of these calls, in the open transaction
/// of the caller.
pub fn allowing(
  transaction: pog.Connection,
  turn_id: String,
  calls: List(#(String, String, String)),
) -> ports.Store {
  ports.Store(..postgres(transaction), use_once: fn(id, action) {
    use _ <- result.try(use_once.within(transaction, id, action))
    send.allow_calls(transaction, id, turn_id, calls)
  })
}
