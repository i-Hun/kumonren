//// Fake stores for handler tests. Every function that a test does not replace
//// fails with a defect, so an unexpected call is visible in the result.

import approvals/domain
import approvals/ports

fn unused() -> ports.StoreError {
  ports.StoreDefect(detail: "the store must not be called")
}

pub fn unreachable() -> ports.Store {
  ports.Store(
    request: fn(_) { Error(unused()) },
    decide: fn(_) { Error(unused()) },
    use_once: fn(_, _) { Error(unused()) },
    cancel: fn(_, _) { Error(unused()) },
  )
}

pub fn request(
  answer: fn(domain.Request) -> Result(Nil, ports.StoreError),
) -> ports.Store {
  ports.Store(..unreachable(), request: answer)
}

pub fn decide(
  answer: fn(domain.Answer) -> Result(domain.Step, ports.StoreError),
) -> ports.Store {
  ports.Store(..unreachable(), decide: answer)
}

pub fn use_once(
  answer: fn(String, domain.Action) -> Result(Nil, ports.StoreError),
) -> ports.Store {
  ports.Store(..unreachable(), use_once: answer)
}

pub fn cancel(
  answer: fn(String, String) -> Result(domain.Step, ports.StoreError),
) -> ports.Store {
  ports.Store(..unreachable(), cancel: answer)
}
