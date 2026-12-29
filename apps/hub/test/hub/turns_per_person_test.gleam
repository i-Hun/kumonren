//// The routes that engines and people use: how many conversations of one person
//// work at once is what the installation says, and another person does not wait.

import gleam/list
import gleam/option.{None}
import hub/config.{Config}
import hub/context.{type Context, Context}
import hub/support

/// The conversations of one person, as one hub sees them.
fn person(hub: Context) -> Context {
  support.in_sandbox(hub, support.fresh("person"))
}

fn send(context: Context, number: Int) -> Nil {
  use _ <- list.each(list.repeat(Nil, number))
  let assert #(202, _) =
    support.message(context, support.fresh("session"), "work")
  Nil
}

/// How many turns engines get until nothing is left for them.
fn claimed_in_a_row(context: Context, count: Int) -> Int {
  case support.claim(context, support.fresh("claim")) {
    #(200, _) -> claimed_in_a_row(context, count + 1)
    reply -> {
      assert reply == #(204, "")
      count
    }
  }
}

pub fn a_person_works_in_as_many_conversations_as_the_setting_says_test() -> Nil {
  use database <- support.with_database
  use limit <- list.each([1, 3, 10])
  let config = Config(..support.configuration(), turns_per_person: limit)
  let hub = Context(..context.build(database, config, None), claim_seconds: 900)
  support.drain(hub)
  let bob = person(hub)
  send(bob, limit + 2)
  assert claimed_in_a_row(bob, 0) == limit

  // Two conversations of the first person wait, and the second one does not.
  let alice = person(hub)
  send(alice, 1)
  assert claimed_in_a_row(alice, 0) == 1
}
