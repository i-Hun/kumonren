//// Fake stores for handler tests. Every function that a test does not replace
//// fails with a defect, so an unexpected call is visible in the result.

import gleam/option.{type Option}
import usage/domain
import usage/ports

fn unused() -> ports.StoreError {
  ports.StoreDefect(detail: "the store must not be called")
}

pub fn set_budget(
  answer: fn(String, String, Int) -> Result(Nil, ports.StoreError),
) -> ports.Store {
  ports.Store(
    set_budget: answer,
    set_limit: fn(_, _, _) { Error(unused()) },
    reserve: fn(_) { Error(unused()) },
    mark_sent: fn(_) { Error(unused()) },
    sent_age_ms: fn(_) { Error(unused()) },
    settle: fn(_, _) { Error(unused()) },
    release: fn(_) { Error(unused()) },
  )
}

pub fn set_limit(
  answer: fn(String, String, Option(Int)) -> Result(Nil, ports.StoreError),
) -> ports.Store {
  ports.Store(..unreachable(), set_limit: answer)
}

pub fn reserve(
  answer: fn(domain.Request) -> Result(domain.Step, ports.StoreError),
) -> ports.Store {
  ports.Store(
    set_budget: fn(_, _, _) { Error(unused()) },
    set_limit: fn(_, _, _) { Error(unused()) },
    reserve: answer,
    mark_sent: fn(_) { Error(unused()) },
    sent_age_ms: fn(_) { Error(unused()) },
    settle: fn(_, _) { Error(unused()) },
    release: fn(_) { Error(unused()) },
  )
}

pub fn mark_sent(
  answer: fn(String) -> Result(Nil, ports.StoreError),
) -> ports.Store {
  ports.Store(
    set_budget: fn(_, _, _) { Error(unused()) },
    set_limit: fn(_, _, _) { Error(unused()) },
    reserve: fn(_) { Error(unused()) },
    mark_sent: answer,
    sent_age_ms: fn(_) { Error(unused()) },
    settle: fn(_, _) { Error(unused()) },
    release: fn(_) { Error(unused()) },
  )
}

pub fn settle(
  answer: fn(String, domain.Measured) -> Result(domain.Step, ports.StoreError),
) -> ports.Store {
  ports.Store(
    set_budget: fn(_, _, _) { Error(unused()) },
    set_limit: fn(_, _, _) { Error(unused()) },
    reserve: fn(_) { Error(unused()) },
    mark_sent: fn(_) { Error(unused()) },
    sent_age_ms: fn(_) { Error(unused()) },
    settle: answer,
    release: fn(_) { Error(unused()) },
  )
}

pub fn release(
  answer: fn(String) -> Result(domain.Step, ports.StoreError),
) -> ports.Store {
  ports.Store(
    set_budget: fn(_, _, _) { Error(unused()) },
    set_limit: fn(_, _, _) { Error(unused()) },
    reserve: fn(_) { Error(unused()) },
    mark_sent: fn(_) { Error(unused()) },
    sent_age_ms: fn(_) { Error(unused()) },
    settle: fn(_, _) { Error(unused()) },
    release: answer,
  )
}

/// This store fails the test with a defect that nobody expects.
pub fn unreachable() -> ports.Store {
  ports.Store(
    set_budget: fn(_, _, _) { Error(unused()) },
    set_limit: fn(_, _, _) { Error(unused()) },
    reserve: fn(_) { Error(unused()) },
    mark_sent: fn(_) { Error(unused()) },
    sent_age_ms: fn(_) { Error(unused()) },
    settle: fn(_, _) { Error(unused()) },
    release: fn(_) { Error(unused()) },
  )
}
