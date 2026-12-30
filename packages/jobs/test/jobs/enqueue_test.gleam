//// A malformed job is rejected before it reaches PostgreSQL. The real queue
//// tests cover inserts, repeats and a key reused with a different payload.

import gleam/erlang/process
import jobs/domain
import jobs/enqueue/handler.{Command}
import pog

const send = Command(queue: "mail", key: "m-1", payload: "hello", attempts: 3)

pub fn invalid_job_never_reaches_the_store_test() -> Nil {
  let database = pog.named_connection(process.new_name("no_queue_pool"))
  assert handler.handle(database, Command(..send, queue: ""))
    == Error(handler.Rejected(domain.InvalidQueue))
  assert handler.handle(database, Command(..send, key: "a\u{0000}"))
    == Error(handler.Rejected(domain.InvalidKey))
  assert handler.handle(database, Command(..send, payload: "a\u{0000}"))
    == Error(handler.Rejected(domain.InvalidPayload))
  assert handler.handle(database, Command(..send, attempts: 0))
    == Error(handler.Rejected(domain.InvalidAttempts))
}
