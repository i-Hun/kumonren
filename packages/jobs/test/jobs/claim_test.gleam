import gleam/option.{None}
import jobs/claim/handler.{Command}
import jobs/ports.{JobStore}

fn store(claimed) {
  JobStore(claim: fn(_, _) { claimed }, finish: fn(_, _) { Ok(True) })
}

pub fn empty_queue_gives_nothing_test() {
  assert handler.handle(store(Ok(None)), Command("mail", 30)) == Ok(None)
}

pub fn job_is_never_held_without_a_lease_test() {
  let unreachable = store(Error(ports.StoreDefect("must not be called")))
  assert handler.handle(unreachable, Command("mail", 0))
    == Error(handler.LeaseTooShort)
}
