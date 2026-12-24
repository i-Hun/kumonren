//// When a key opens something.

import api_keys/domain.{type Turned, Key, Shown}
import gleam/list
import gleam/option.{None}

pub fn only_a_key_that_works_and_does_not_hurry_opens_test() -> Nil {
  let key = Key(id: "a", person_id: "p", name: "n", team: None, agent: None)
  let judged = fn(revoked, expired, requests) {
    domain.judge(Shown(key, domain.state(revoked:, expired:), requests))
  }
  assert judged(False, False, 1) == Ok(key)
  assert judged(False, False, domain.minute_limit) == Ok(key)
  let refused: List(#(Bool, Bool, Int, Turned)) = [
    #(False, False, domain.minute_limit + 1, domain.TooFast),
    #(False, True, 1, domain.KeyExpired),
    #(True, False, 1, domain.KeyRevoked),
    // What the owner did says more than the time.
    #(True, True, domain.minute_limit + 1, domain.KeyRevoked),
  ]
  use #(revoked, expired, requests, turned) <- list.each(refused)
  assert judged(revoked, expired, requests) == Error(turned)
}
