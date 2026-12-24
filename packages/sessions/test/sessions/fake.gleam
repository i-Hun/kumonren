//// A turn store for the slice tests: each test gives the one port it needs.

import sessions/ports

pub fn turns() -> ports.TurnStore {
  ports.TurnStore(
    open: unused,
    claim: unused,
    renew: unused,
    complete: unused,
    fail: unused,
    read: unused,
    stop: unused,
    confirm_stop: unused,
    close_stopped: fn() { unused(Nil) },
    end_unfinished: fn() { unused(Nil) },
  )
}

fn unused(_: request) -> Result(answer, ports.StoreError) {
  Error(ports.StoreDefect("unused"))
}
