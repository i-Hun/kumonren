//// Behaviour of the slice with a fake store. No database needed.

import jobs/domain
import jobs/enqueue/handler.{Command}
import jobs/ports.{JobInserter}

const send = Command(queue: "mail", key: "m-1", payload: "hello", attempts: 3)

fn handle(
  command: handler.Command,
  stored: Result(domain.Stored, ports.StoreError),
) -> Result(handler.Receipt, handler.Refusal) {
  handler.handle(JobInserter(insert: fn(_) { stored }), command)
}

pub fn new_job_is_enqueued_test() -> Nil {
  assert handle(send, Ok(domain.Added)) == Ok(handler.Enqueued)
}

pub fn same_job_is_not_added_twice_test() -> Nil {
  assert handle(send, Ok(domain.AlreadyThere("hello"))) == Ok(handler.Repeated)
}

pub fn key_with_another_payload_is_refused_test() -> Nil {
  assert handle(send, Ok(domain.AlreadyThere("bye")))
    == Error(handler.KeyReused)
}

pub fn invalid_job_never_reaches_the_store_test() -> Nil {
  let refused = fn(command) {
    handle(command, Error(ports.StoreDefect("must not be called")))
  }
  assert refused(Command(..send, queue: ""))
    == Error(handler.Rejected(domain.InvalidQueue))
  assert refused(Command(..send, key: "a\u{0000}"))
    == Error(handler.Rejected(domain.InvalidKey))
  assert refused(Command(..send, payload: "a\u{0000}"))
    == Error(handler.Rejected(domain.InvalidPayload))
  assert refused(Command(..send, attempts: 0))
    == Error(handler.Rejected(domain.InvalidAttempts))
}
