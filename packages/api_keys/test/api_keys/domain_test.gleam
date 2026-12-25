//// When a key opens something.

import api_keys/domain.{type Turned, Key, Person, Shown, Team}
import gleam/list
import gleam/option.{None}

pub fn only_a_key_that_works_and_does_not_hurry_opens_test() -> Nil {
  let key = Key(id: "a", owner: Person("p"), name: "n", team: None, agent: None)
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

pub fn a_key_of_a_team_acts_as_nobody_else_test() -> Nil {
  let key = fn(owner) {
    Key(id: "0a", owner:, name: "n", team: None, agent: None)
  }
  assert domain.principal(key(Person("p"))) == "p"
  let principal = domain.principal(key(Team("ops")))
  assert domain.key_of_principal(principal) == Ok("0a")
  assert domain.key_of_principal("p") == Error(domain.NotOfKey("p"))
  assert domain.owner_from_text("ops") == Error(domain.UnknownOwner("ops"))
}

pub fn the_name_of_a_conversation_tells_its_key_test() -> Nil {
  let name = domain.conversation("0a", "orders-of-today")
  assert domain.key_of_conversation(name) == Ok("0a")
  use other <- list.each(["", "orders", "key-0a", "keys-0a-orders"])
  assert domain.key_of_conversation(other) == Error(domain.NotOfKey(other))
}
