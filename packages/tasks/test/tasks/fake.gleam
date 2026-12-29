//// A fake store for handler tests. Every function that a test does not replace
//// fails with a defect, so an unexpected call is visible in the result.

import tasks/ports

pub const called = ports.StoreDefect(detail: "the store was called")

pub fn unreachable() -> ports.Store {
  ports.Store(
    create: fn(_) { Error(called) },
    get: fn(_, _) { Error(called) },
    change_link: fn(_, _) { Error(called) },
    claim: fn(_) { Error(called) },
    heartbeat: fn(_, _) { Error(called) },
    end_attempt: fn(_, _, _) { Error(called) },
    answer: fn(_, _, _, _) { Error(called) },
    cancel: fn(_, _) { Error(called) },
    list: fn(_, _) { Error(called) },
    reorder: fn(_) { Error(called) },
    waiting_for: fn(_, _) { Error(called) },
    assign: fn(_) { Error(called) },
    attempts: fn(_, _) { Error(called) },
    running: fn(_) { Error(called) },
  )
}
